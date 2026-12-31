# Inspect the same per-dataset buffers outside the timed runs.
Code.require_file("ingest.exs", __DIR__)

defmodule DetachmentAudit do
  alias Obscura.Internal.ResultText

  def run do
    summary =
      for line <- IO.stream(:stdio, :line), into: %{} do
        data = Jason.decode!(line)
        [{name, rows}] = Map.to_list(data)
        {prepared, _} = PostalBatchInput.prepare(data, ["--detach"])
        true = data == prepared
        texts = Enum.map(rows, &hd/1)
        shared = Enum.filter(texts, &ResultText.borrowed?/1)
        {:ok, native} = Obscura.Input.prepare_texts(texts)
        ^native = Enum.map(prepared[name], &hd/1)
        false = Enum.any?(native, &ResultText.borrowed?/1)

        {name,
         %{
           documents: length(rows),
           detached: length(shared),
           copied_bytes: bytes(shared),
           text_bytes: bytes(texts)
         }}
      end

    IO.write(Jason.encode!(summary))
  end

  defp bytes(texts), do: texts |> Enum.map(&byte_size/1) |> Enum.sum()
end

DetachmentAudit.run()
