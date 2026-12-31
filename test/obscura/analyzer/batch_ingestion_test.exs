defmodule Obscura.Analyzer.BatchIngestionTest do
  use ExUnit.Case, async: true

  alias Obscura.Input
  alias Obscura.Internal.ResultText

  defmodule Reader do
    @behaviour Obscura.Recognizer

    @impl true
    def name, do: :batch_reader

    @impl true
    def supported_entities, do: [:email]

    @impl true
    def analyze(text, opts) do
      send(Keyword.fetch!(opts, :owner), {:single, ResultText.borrowed?(text)})
      []
    end

    @impl true
    def analyze_many(texts, opts) do
      send(Keyword.fetch!(opts, :owner), {:batch, Enum.map(texts, &ResultText.borrowed?/1)})
      List.duplicate([], length(texts))
    end
  end

  defp slice do
    value = String.duplicate("東京 ", 30) <> "Zoë <zoe@example.org>"
    buffer = "head" <> value <> String.duplicate("x", 65_536)
    part = binary_part(buffer, 4, byte_size(value))
    assert ResultText.borrowed?(part)
    part
  end

  test "copies borrowed binaries only and reuses an independent list" do
    part = slice()
    owned = :binary.copy(part)
    texts = [part, owned, "", "短", part]
    assert {:ok, prepared} = Input.prepare_texts(texts)
    assert prepared == texts
    refute Enum.any?(prepared, &ResultText.borrowed?/1)
    assert :erts_debug.same(owned, Enum.at(prepared, 1))
    assert {:ok, again} = Input.prepare_texts(prepared)
    assert :erts_debug.same(prepared, again)
    assert {:ok, []} = Input.prepare_texts([])
  end

  test "validation precedes detachment, including malformed and improper lists" do
    assert {:error, :invalid_utf8} = Obscura.analyze_many([slice(), <<255>>])

    for texts <- [[<<255>>, nil], [slice() | :invalid]] do
      assert {:error, :invalid_analyze_many_texts} = Obscura.analyze_many(texts)
    end
  end

  test "batch recognizers receive independent texts in serial and parallel execution" do
    part = slice()
    opts = [entities: [:email], built_ins: false, recognizers: [{Reader, owner: self()}]]

    for parallel <- [false, true] do
      assert {:ok, [[], []]} =
               Obscura.analyze_many([part, "short"], [parallel_recognizers: parallel] ++ opts)

      assert_received {:batch, [false, false]}
    end

    assert {:ok, []} = Obscura.analyze(part, opts)
    assert_received {:single, true}
  end

  test "byte offsets and replacement ranges survive multibyte prefixes and repeated texts" do
    texts = [slice(), "clean", slice()]
    opts = [profile: :fast, entities: [:email]]
    assert {:ok, results} = Obscura.analyze_many(texts, opts)
    assert [[match], [], [match]] = results
    assert match.text == "zoe@example.org"

    for {text, spans} <- Enum.zip(texts, results) do
      assert {:ok, ^spans} = Obscura.analyze(text, opts)
      assert Obscura.anonymize(text, spans) == Obscura.redact(text, opts)
    end
  end
end
