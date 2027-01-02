# Measure the backing binaries kept by a consumer after the input batches are gone.
defmodule RetainedResults do
  alias Obscura.Eval.Operational.Dataset
  alias Obscura.Internal.ResultText
  alias Obscura.Spacy.Serving

  def run(revision, out) do
    {:ok, data} = Dataset.load(:generated_large_template_heldout)
    batch = Jason.encode!(Enum.map(data.samples, & &1.text))
    Code.put_compiler_option(:ignore_module_conflict, true)
    {:ok, runtime} = Obscura.Profile.prepare(:efficient, workers: 1, offline: true)
    opts = [profile: runtime, include_text: false, telemetry: false]

    try do
      index =
        batch
        |> Jason.decode!()
        |> Enum.find_index(fn text ->
          ResultText.borrowed?(text) and
            match?({:ok, %{items: [], text: ^text}}, Obscura.redact(text, opts))
        end)

      results =
        for variant <- [:before, :after, :copy], into: %{} do
          path = "lib/obscura/anonymizer/engine.ex"

          source =
            if variant == :before do
              {body, 0} = System.cmd("git", ["show", revision <> ":" <> path])
              body
            else
              File.read!(path)
            end

          Code.compile_string(source, path)
          decoder = if variant == :copy, do: [strings: :copy], else: []

          outputs =
            for _ <- 1..256 do
              text = batch |> :binary.copy() |> Jason.decode!(decoder) |> Enum.at(index)
              {:ok, %{items: [], status: :ran, text: output}} = Obscura.redact(text, opts)
              ^text = output
              output
            end

          {variant, Task.async(fn -> measure(outputs) end) |> Task.await(:infinity)}
        end

      [digest] = for {_, row} <- results, uniq: true, do: row.sha256
      true = is_binary(digest)
      %{failures: 0} = Serving.status(runtime.resources.spacy)

      report = %{
        revision: revision,
        batch_bytes: byte_size(batch),
        index: index,
        results: results
      }

      File.write!(out, Jason.encode!(report, pretty: true) <> "\n")
      IO.inspect(report)
    after
      Serving.stop(runtime.resources.spacy)
    end
  end

  defp measure(outputs) do
    :erlang.garbage_collect()
    {:binary, refs} = Process.info(self(), :binary)
    unique = Enum.uniq_by(refs, &elem(&1, 0))

    %{
      count: length(outputs),
      borrowed: Enum.count(outputs, &ResultText.borrowed?/1),
      output_bytes: Enum.sum(Enum.map(outputs, &byte_size/1)),
      off_heap_bytes: Enum.sum(Enum.map(unique, &elem(&1, 1))),
      distinct_binaries: length(unique),
      sha256: Base.encode16(:crypto.hash(:sha256, outputs))
    }
  end
end

[revision, out] = System.argv()
RetainedResults.run(revision, out)
