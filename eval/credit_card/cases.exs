# Synthetic Luhn witnesses covering the three Maestro prefix ranges.
short = ~w(501800000009 561200000009 587400000002 630400000000 676200000005)

positive =
  for number <- short, separator <- ["", " ", "-", "\u00A0", "\u202F"] do
    grouped =
      number
      |> String.codepoints()
      |> Enum.chunk_every(4)
      |> Enum.map_join(separator, &Enum.join/1)

    {"💳 ", grouped, "."}
  end

cases =
  positive ++
    [
      {"Credit card number is ", "060400000000", "."},
      {"PAN: ", "060400000000", ""},
      {"", "4111111111111111", " 123"},
      {"123 ", "4111111111111111", ""},
      {"", "4111111111111111", "-end"},
      {"", "4111 1111 1111 1111", ""},
      {"", "378282246310005", ""},
      {"", "4111111111111111110", ""}
    ]

negative =
  for number <- short, prefix <- ["+", "Phone: ", "Order number: ", "Invoice #"] do
    prefix <> number
  end

controls =
  negative ++
    [
      "060400000000",
      "Card: 501800000008",
      "4111111111111112",
      "41111111111111111234",
      "CVV: 123",
      "CVC 1234"
    ]

for profile <- Obscura.Profile.names() do
  {:ok, runtime} = Obscura.Profile.prepare(profile, offline: true, emily_fallback: :raise)
  opts = [profile: runtime, include_text: false, telemetry: false]

  try do
    exact =
      Enum.count(cases, fn {prefix, number, suffix} ->
        text = prefix <> number <> suffix
        {:ok, spans} = Obscura.analyze(text, opts)
        {:ok, result} = Obscura.anonymize(text, spans, telemetry: false)

        matches =
          for span <- spans, span.entity == :credit_card, do: {span.byte_start, span.byte_end}

        matches == [{byte_size(prefix), byte_size(prefix <> number)}] and
          result.text == prefix <> "[CREDIT_CARD]" <> suffix
      end)

    flagged =
      Enum.count(controls, fn text ->
        {:ok, spans} = Obscura.analyze(text, opts)
        Enum.any?(spans, &(&1.entity == :credit_card))
      end)

    IO.inspect({profile, exact, length(cases), flagged, length(controls)})
  after
    if profile == :efficient, do: Obscura.Spacy.Serving.stop(runtime.resources.spacy)
  end
end
