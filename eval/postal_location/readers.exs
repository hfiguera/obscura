Code.require_file("eval/privacy_differential/cases.exs")

defmodule PostalReaders do
  @moduledoc false
  @behaviour Obscura.Operator.Custom
  @impl true
  def apply(value, context, opts) do
    send(opts.pid, {:read, context.entity, value})
    {:ok, "[FIELD]"}
  end

  def collect do
    receive do
      {:read, k, v} -> [[k, v] | collect()]
    after
      0 -> []
    end
  end

  def run do
    {:ok, runtime} = Obscura.Profile.prepare(:efficient, offline: true)
    reader = %{type: :custom, module: __MODULE__, options: %{pid: self()}}

    rows =
      for %{id: id, text: text, reader: %{entity: entity, values: values}, entities: filter} <-
            Obscura.Eval.PrivacyDifferential.Cases.generate(17039, 128) do
        opts = [profile: runtime, include_text: false, telemetry: false]
        options = if is_nil(filter), do: opts, else: Keyword.put(opts, :entities, filter)
        ops = [operators: Map.put(%{street_address: %{type: :replace}}, entity, reader)]
        {:ok, spans} = Obscura.analyze(text, options)
        {:ok, _} = Obscura.redact(text, ops ++ options)
        raw = collect()
        {:ok, _} = Obscura.redact(%{note: text}, ops ++ options)
        structured = collect()
        {:ok, _} = Obscura.anonymize(text, spans, ops)
        typed = collect()
        {:ok, [batch]} = Obscura.analyze_many([text], options)
        {:ok, _} = Obscura.anonymize(text, batch, ops)
        batched = collect()
        [id, Enum.map(values, &[entity, &1]), raw, structured, typed, batched]
      end

    # Compare whole callback traces across builds without exporting individual values.
    mismatch =
      Enum.count(rows, fn [_, expected | calls] ->
        Enum.any?(calls, &(&1 != expected))
      end)

    extra =
      Enum.count(rows, fn [_, expected | calls] ->
        Enum.any?(calls, fn call -> Enum.any?(call, &(&1 not in expected)) end)
      end)

    digest = :crypto.hash(:sha256, Jason.encode!(rows)) |> Base.encode16(case: :lower)

    IO.puts(
      Jason.encode!(%{
        cases: length(rows),
        differing: mismatch,
        unexpected_values: extra,
        trace_sha256: digest
      })
    )

    Obscura.Spacy.Serving.stop(runtime.resources.spacy)
  end
end

PostalReaders.run()
