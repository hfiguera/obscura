# Run the same script and registry examples in both checkouts.
[examples_path] = System.argv()
examples = File.read!(examples_path) |> String.split()
89 = length(examples)
89 = examples |> Enum.map(&binary_part(&1, 0, 2)) |> Enum.uniq() |> length()

for profile <- Obscura.Profile.names() do
  {:ok, runtime} = Obscura.Profile.prepare(profile, offline: true, emily_fallback: :raise)
  opts = [profile: runtime, include_text: false, telemetry: false]

  try do
    counts =
      for <<country::binary-size(2), _::binary-size(2), rest::binary>> = value <- examples,
          grouped =
            value
            |> String.downcase()
            |> String.codepoints()
            |> Enum.chunk_every(4)
            |> Enum.map_join(" ", &Enum.join/1),
          {name, prefix, number, suffix} <- [
            {:compact, "", value, ""},
            {:prose, "from ", value, " was received."},
            {:print, "from ", grouped, " was received."},
            {:overlap, "GB00 ", value, "."},
            {:bad_check, "", country <> "00" <> rest, ""},
            {:embedded, "", value <> "9", ""}
          ] do
        text = prefix <> number <> suffix
        {:ok, results} = Obscura.analyze(text, opts)
        {:ok, redacted} = Obscura.anonymize(text, results, telemetry: false)
        spans = for r <- results, r.entity == :iban, do: {r.byte_start, r.byte_end}

        if name in [:bad_check, :embedded] do
          {name, spans == []}
        else
          exact = spans == [{byte_size(prefix), byte_size(prefix <> number)}]
          clean = redacted.text == prefix <> "[IBAN]" <> suffix
          prefix_changed = not String.starts_with?(redacted.text, prefix)
          {name, exact, clean, prefix_changed}
        end
      end

    IO.inspect({profile, Enum.frequencies(counts)})
  after
    if profile == :efficient, do: Obscura.Spacy.Serving.stop(runtime.resources.spacy)
  end
end
