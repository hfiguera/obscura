# Run under mix in Linux CI, or with elixir on the verified release archive
# from an empty temporary directory. All examples are synthetic.
case System.argv() do
  [] ->
    :ok

  [archive] ->
    {:ok, [{_, contents}]} =
      :erl_tar.extract(String.to_charlist(archive), [:memory, files: [~c"contents.tar.gz"]])

    File.mkdir!("package")
    :ok = :erl_tar.extract({:binary, contents}, [:compressed, cwd: ~c"package"])
    Mix.install([{:obscura, path: Path.expand("package")}])
end

Code.require_file("../privacy_differential/cases.exs", __DIR__)

defmodule ReaderGate do
  @behaviour Obscura.Operator.Custom

  @impl true
  def apply(value, %{entity: entity}, %{owner: pid, ref: ref, entity: entity}) do
    send(pid, {ref, value})
    {:ok, "[CITY]"}
  end

  # Neither expected values nor protected bytes come from analyzer spans.
  @cases [
    {"Address: Austin / Security answer: Dublin", nil, ["Dublin"]},
    {"Address: San Francisco Access Key: Secret123", nil, ["Secret123"]},
    {"Address: San José - Ref #K74200012", "San José", ["K74200012"]},
    {"Address: Las Vegas / Ref #K74200012", "Las Vegas", ["K74200012"]},
    {"Address: Boston | PIN 81936", "Boston", ["81936"]},
    {"Address: Boston | Employee ID: HR-483921", "Boston", ["HR-483921"]},
    {"Address: Boston; jane@example.com", "Boston", ["jane@example.com"]},
    {"Address: Boston, Passport K74200001", "Boston", ["K74200001"]},
    {"Address: Boston | Phone 202-555-0188", "Boston", ["202-555-0188"]},
    {"Address: Boston | Password Orchid", "Boston", ["Orchid"]},
    {"Address: 42 Oak Street, Boston | PIN 1234", "Boston", ["Oak Street", "1234"]},
    {"Address: 73 Oak Street,\nSuite 3B\nBoston, MA 02108", "Boston", ["02108"]},
    {"Address: 51 Rue des Fleurs, San José", "San José", ["Fleurs"]},
    {"Address: 42 Érable Lane；Suite D, Montréal", "Montréal", ["Érable", "Suite D"]}
  ]

  def run do
    {:ok, runtime} = Obscura.Profile.prepare(:efficient, offline: true)

    try do
      for {{text, city, private}, id} <- Enum.with_index(@cases),
          filter <- [nil, [:location]] do
        traces = exercise(runtime, text, filter, :location, %{})

        for {path, calls, redacted} <- traces do
          expected = List.wrap(city)

          unless calls == expected and String.contains?(redacted, "[CITY]") == (city != nil) and
                   not String.contains?(redacted, expected ++ private) do
            raise "Operator isolation failed for case #{id} in #{path}"
          end
        end
      end

      IO.puts("Passed #{length(@cases)} fields with two entity selections and four workflows")
      differential(runtime)
    after
      Obscura.Spacy.Serving.stop(runtime.resources.spacy)
    end
  end

  # A model may decline a disputed match. Block unapproved or duplicate
  # reads on every path and report withheld values separately.
  defp differential(runtime) do
    withheld =
      for %{id: id, text: text, reader: %{entity: entity, values: allowed}, entities: filter} <-
            Obscura.Eval.PrivacyDifferential.Cases.generate(17039, 128) do
        traces = exercise(runtime, text, filter, entity, %{street_address: %{type: :replace}})

        for {path, calls, redacted} <- traces do
          if calls -- allowed != [] or Enum.any?(allowed, &String.contains?(redacted, &1)) do
            raise "Unexpected reader access or visible field in generated case #{id} on #{path}"
          end
        end

        Enum.any?(traces, fn {_, calls, _} -> allowed -- calls != [] end)
      end

    IO.puts(
      "Passed #{length(withheld)} generated cases. Cases with withheld reads: #{Enum.count(withheld, & &1)}"
    )
  end

  defp exercise(runtime, text, filter, entity, defaults) do
    opts = [profile: runtime, include_text: false, telemetry: false]
    opts = if filter, do: Keyword.put(opts, :entities, filter), else: opts
    {:ok, spans} = Obscura.analyze(text, opts)
    {:ok, [batch]} = Obscura.analyze_many([text], opts)

    for path <- [:direct, :structured, :typed, :batch] do
      ref = make_ref()

      reader = %{
        type: :custom,
        module: __MODULE__,
        options: %{owner: self(), ref: ref, entity: entity}
      }

      ops = [operators: Map.put(defaults, entity, reader)]

      {:ok, output} =
        case path do
          :direct -> Obscura.redact(text, ops ++ opts)
          :structured -> Obscura.redact(%{note: text}, ops ++ opts)
          :typed -> Obscura.anonymize(text, spans, ops)
          :batch -> Obscura.anonymize(text, batch, ops)
        end

      redacted = if path == :structured, do: output.data.note, else: output.text

      {path, reads(ref), redacted}
    end
  end

  defp reads(ref) do
    receive do
      {^ref, value} -> [value | reads(ref)]
    after
      0 -> []
    end
  end
end

ReaderGate.run()
