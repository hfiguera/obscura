defmodule Obscura.Profile.HybridLocationTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Recognizer.NER.{FakeServing, ModelRegistry}

  defmodule LocationReader do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, _context, options) do
      send(options.pid, {:location, value})
      {:ok, "[PLACE]"}
    end
  end

  defp options(profile, prefix, name, score, label \\ "LOC") do
    {:ok, model} = ModelRegistry.fetch(:tner_roberta_large_ontonotes5)

    serving =
      FakeServing.new([
        %{
          label: label,
          start: byte_size(prefix),
          end: byte_size(prefix <> name),
          offset_unit: :byte,
          score: score
        }
      ])

    resources =
      case profile do
        :balanced -> [serving: serving]
        :accurate -> [primary_serving: serving, location_serving: FakeServing.new([])]
      end

    [profile: profile, entities: [:location], ner: model.policy, include_text: false] ++ resources
  end

  property "numbered postal context accepts only the model's location bytes" do
    check all(
            number <- integer(1..999_999),
            name <- member_of(["Linden Grove", "Cedar Mews", "São Félix", "O’Neill Gardens"]),
            prefix <- member_of(["", "📬 Ship to ", "Destinatário\n", "Route: "]),
            locality <-
              member_of([
                "New Orleans",
                "Madrid",
                "Boston 02108",
                "75001 Paris",
                "San José, CA 95110-1234",
                "Apt. 205",
                "Unit 3B",
                "STE #91"
              ]),
            confidence <- integer(920..959)
          ) do
      start = prefix <> Integer.to_string(number) <> " "
      ending = ", " <> locality <> " | email: test@example.org"
      text = start <> name <> ending
      score = confidence / 1000

      for profile <- [:balanced, :accurate] do
        opts = options(profile, start, name, score)
        assert {:ok, [span]} = Obscura.analyze(text, opts)
        assert span.entity == :location
        assert span.score == score
        assert span.metadata.context_source == :postal_layout
        assert span.text == nil
        assert {span.byte_start, span.byte_end} == {byte_size(start), byte_size(start <> name)}
        assert {:ok, redacted} = Obscura.redact(text, opts)
        assert redacted.text == start <> "[REDACTED]" <> ending
      end
    end
  end

  property "an embedded 'in' and unrelated numbers never supply postal context" do
    check all(
            name <- member_of(["Linden Grove", "Pine Vista", "King Hall"]),
            {prefix, ending} <-
              member_of([
                {"Meeting at ", ", Boston 02108"},
                {"Invoice: 42 ", ", Boston 02108"},
                {"Order: **42 ", ", Boston**"},
                {"item42 ", ", Boston 02108"},
                {"42 ", ", Boston won the game"},
                {"42 ", ", Boston\n02108"},
                {"42 ", ", Ticket 12345"},
                {"42 ", ", Boston 02108A"},
                {"42 ", ", Phone: 12345"},
                {"42 ", " | Boston 02108"}
              ])
          ) do
      for profile <- [:balanced, :accurate] do
        opts = options(profile, prefix, name, 0.93)
        assert {:ok, []} = Obscura.analyze(prefix <> name <> ending, opts)
      end
    end
  end

  property "a formatted address grants a location callback only the model span" do
    check all(
            marker <- member_of(["", "*", "**"]),
            number <- integer(1..999_999),
            city <- member_of(["New Orleans", "Cape Town", "Lyon"])
          ) do
      prefix = "📦 " <> marker <> Integer.to_string(number) <> " "
      name = "Cedar Mews"
      suffix = ", " <> city <> marker <> " | Email: team@example.org"
      text = prefix <> name <> suffix
      op = %{type: :custom, module: LocationReader, options: %{pid: self()}}

      for profile <- [:balanced, :accurate] do
        opts = options(profile, prefix, name, 0.94)
        policy = [entities: [:location, :email], operators: %{location: op}]
        assert {:ok, result} = Obscura.redact(text, Keyword.merge(opts, policy))
        assert result.text == prefix <> "[PLACE], " <> city <> marker <> " | Email: [REDACTED]"
        assert_received {:location, ^name}
        refute_received {:location, _}
      end
    end
  end

  test "postal evidence respects thresholds, context limits, scope and allow lists" do
    prefix = "37 "
    name = "Cedar Mews"
    text = prefix <> name <> ", Boston 02108"

    for profile <- [:balanced, :accurate] do
      opts = options(profile, prefix, name, 0.93)
      assert {:ok, [[span]]} = Obscura.analyze_many([text], opts)
      assert span.metadata.context_source == :postal_layout
      assert {:ok, []} = Obscura.analyze(text, options(profile, prefix, name, 0.919))
      assert {:ok, []} = Obscura.analyze(text, options(profile, prefix, name, 0.99, "FAC"))

      for override <- [
            [context_prefix_count: 0],
            [context_suffix_count: 1],
            [score_threshold: 0.95],
            [context_policies: %{location: %{require_context_below: 0.99}}],
            [entities: [:email]],
            [allow_list: [%{entity: :location, values: [name]}]]
          ] do
        assert {:ok, []} = Obscura.analyze(text, Keyword.merge(opts, override))
      end
    end
  end
end
