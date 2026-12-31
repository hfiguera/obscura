defmodule PostalControls do
  @moduledoc false

  # Design checks for the ambiguity rules. Deliberately independent of
  # the four benchmark inputs. These are not held-out quality estimates.
  @negative [
    {"State: Active", "Active"},
    {"State: Disabled", "Disabled"},
    {"Location: Offline", "Offline"},
    {"Location: Remote", "Remote"},
    {"City: Not Provided", "Not Provided"},
    {"Country: Not Specified", "Not Specified"},
    {"County: See Above", "See Above"},
    {"Destination: TBD", "TBD"},
    {"34 Valley Road, Thanks", "Thanks"},
    {"34 Valley Road, Dr. Casey", "Dr. Casey"},
    {"34 Valley Road, Leave At Door", "Leave At Door"},
    {"34 Valley Road, Regards", "Regards"}
  ]
  @positive [
    {"City: Remote", "Remote"},
    {"City: Fort Collins", "Fort Collins"},
    {"State: Oregon", "Oregon"},
    {"Location: Hong Kong", "Hong Kong"},
    {"City: 東京", "東京"},
    {"Country: New Zealand", "New Zealand"},
    {"Destination: São Paulo", "São Paulo"},
    {"87 Lake Road, Dr. Phillips, FL 32819", "Dr. Phillips"},
    {"34 Valley Road, Dublin", "Dublin"},
    {"90 Oak Street, 10115 Berlin", "Berlin"},
    {"City: Montréal; Postal Code: H2X 1Y4", "Montréal"},
    {"42 Grand Avenue, Toronto, ON M5V 2T6", "Toronto"}
  ]

  def run do
    {:ok, runtime} = Obscura.Profile.prepare(:efficient, offline: true)

    try do
      results =
        for {name, profile} <- [fast: :fast, efficient: runtime], into: %{} do
          {:ok, %{supported_entities: entities}} = Obscura.Profile.fetch(name)
          14 = length(entities)
          opts = [profile: profile, entities: entities, include_text: false, telemetry: false]
          {name, %{negative: check(@negative, opts), positive: check(@positive, opts)}}
        end

      IO.puts(Jason.encode!(results))
    after
      Obscura.Spacy.Serving.stop(runtime.resources.spacy)
    end
  end

  defp check(cases, opts) do
    rows =
      for {text, value} <- cases do
        {a, size} = :binary.match(text, value)
        {:ok, spans} = Obscura.analyze(text, opts)
        {:ok, redacted} = Obscura.redact(text, opts)

        exact =
          Enum.any?(
            spans,
            &(&1.entity == :location and &1.byte_start == a and &1.byte_end == a + size)
          )

        touched =
          Enum.any?(redacted.items, &(&1.source_byte_start < a + size and &1.source_byte_end > a))

        {exact, touched}
      end

    %{
      cases: length(rows),
      exact_location: Enum.count(rows, &elem(&1, 0)),
      any_replacement: Enum.count(rows, &elem(&1, 1))
    }
  end
end

PostalControls.run()
