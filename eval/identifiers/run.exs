defmodule IdentifierBenchmark do
  @moduledoc false
  @entities ~w(person location email phone us_ssn credit_card ip_address date_time)a

  defp email_controls(opts) do
    {emails, _} = Code.eval_file("emails.exs", __DIR__)

    hits =
      for email <- emails do
        prefix = "📨 "
        text = prefix <> email <> "; PIN: 9845"
        {:ok, found} = Obscura.analyze(text, opts)

        Enum.any?(
          found,
          &(&1.entity == :email and &1.start == byte_size(prefix) and
              &1.end == byte_size(prefix <> email))
        )
      end

    %{exact: Enum.count(hits, & &1), total: length(hits)}
  end

  def run([mode, name, input, output]) do
    profile = Map.fetch!(%{"fast" => :fast, "efficient" => :efficient}, name)
    bytes = File.read!(input)
    digest = Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)
    manifest = File.read!("eval/efficient/accuracy-selection.json") |> Jason.decode!()
    ^digest = manifest["splits"][Path.basename(input, ".json")]["prepared_sha256"]
    rows = Jason.decode!(bytes, strings: :copy)
    {:ok, runtime} = Obscura.Profile.prepare(profile, offline: true)
    opts = [profile: runtime, include_text: false, telemetry: false]

    try do
      for row <- Enum.take(rows, 60), do: redact(row, opts)
      result = measure(mode, rows, opts)
      report = %{input: digest, profile: name, result: result}

      report =
        if mode == "accuracy", do: Map.put(report, :emails, email_controls(opts)), else: report

      File.write!(output, Jason.encode!(report))
    after
      if runtime.resources[:spacy], do: Obscura.Spacy.Serving.stop(runtime.resources.spacy)
    end
  end

  defp redact(row, opts) do
    {:ok, %{status: :ran, items: items}} = Obscura.redact(row["text"], opts)
    items
  end

  defp measure("accuracy", rows, opts) do
    scoped = Keyword.put(opts, :entities, @entities)

    for row <- rows do
      {:ok, found} = Obscura.analyze(row["text"], scoped)
      spans = Enum.map(found, &[&1.entity, &1.byte_start, &1.byte_end])
      ranges = Enum.map(redact(row, opts), &[&1.source_byte_start, &1.source_byte_end])
      [row["id"], spans, ranges]
    end
  end

  defp measure("time", rows, opts) do
    for row <- rows do
      start = System.monotonic_time()
      _ = redact(row, opts)
      System.convert_time_unit(System.monotonic_time() - start, :native, :nanosecond)
    end
  end
end

IdentifierBenchmark.run(System.argv())
