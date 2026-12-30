# Compare callers that omit profile separately from the named profile runs.
[output] = System.argv()
alias Obscura.Eval.Operational.Dataset

for name <- Dataset.names() do
  {:ok, data} = Dataset.load(name)
  opts = [conflict_strategy: :none, include_text: false, telemetry: false]

  rows =
    for sample <- data.samples do
      {:ok, candidates} = Obscura.analyze(sample.text, opts)
      {:ok, result} = Obscura.anonymize(sample.text, candidates, telemetry: false)
      predicted = Obscura.Conflict.resolve(candidates, :default)
      spans = fn list -> Enum.map(list, &[&1.entity, &1.byte_start, &1.byte_end]) end
      ranges = Enum.map(result.items, &[&1.source_byte_start, &1.source_byte_end])
      [spans.(sample.spans), spans.(predicted), ranges, nil]
    end

  texts = Enum.map(data.samples, & &1.text)
  digest = :crypto.hash(:sha256, Jason.encode!(texts)) |> Base.encode16()
  File.write!(Path.join(output, "default-#{name}.json"), Jason.encode!([digest, rows]))
end
