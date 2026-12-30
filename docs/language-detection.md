# Language Detection

Obscura provides safe language normalization and a language detector behavior.

The default remains:

```text
language: :en
detect_language: false
```

Supported normalized tags are:

```text
[:en, :es, :fr, :de, :pt, :it, :unknown]
```

String language tags are mapped through this allow-list. Obscura never calls `String.to_atom/1` on user input.

Real language detection is optional and caller-provided:

```elixir
defmodule MyApp.LanguageDetector do
  @behaviour Obscura.Language.Detector

  def detect(_text, _opts), do: {:ok, :en}
end

Obscura.analyze("Email jane@example.com",
  detect_language: true,
  language_detector: MyApp.LanguageDetector
)
```

If `detect_language: true` is used without a detector, Obscura returns a safe error.

`Obscura.analyze_many/2` detects and normalizes the language of each input
independently. Texts with the same detected language share an NLP/recognizer
batch, and results retain the original input order. Precomputed NLP artifacts
remain paired with their original texts. Detection errors or unsupported tags
fail the batch without returning partial results. Empty batches do not invoke
the detector. With detection disabled, the explicit `:language` (or default
`:en`) applies to the entire batch.
