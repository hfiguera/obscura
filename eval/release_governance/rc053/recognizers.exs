# Exercise each profile on synthetic text with the release's offline assets.
alias Obscura.Recognizer.PatternDefinition

account =
  PatternDefinition.new!(
    name: :internal_account,
    entity: :account,
    patterns: [%{name: :internal, regex: ~r/\bAB-[0-9]{2}-[0-9]{5}\b/, score: 0.99}]
  )

extension =
  PatternDefinition.new!(
    name: :extension,
    entity: :phone,
    patterns: [%{name: :digits, regex: ~r/\bext\. [0-9]{4}\b/, score: 0.99}]
  )

for profile <- Obscura.Profile.names() do
  {:ok, runtime} = Obscura.Profile.prepare(profile, offline: true, emily_fallback: :raise)

  try do
    text = "Rachel works at Google in Paris. Please call about AB-24-10293 on Friday."
    opts = [profile: runtime, entities: [:person, :location, :account], recognizers: [account]]
    {:ok, hits} = Obscura.analyze(text, opts)
    {:ok, [^hits]} = Obscura.analyze_many([text], opts)
    true = Enum.any?(hits, &(&1.entity == :account and &1.text == "AB-24-10293"))

    if profile != :fast do
      true = Enum.any?(hits, &(&1.entity == :location and &1.text == "Paris"))
    end

    {:ok, result} =
      Obscura.redact(text, [operators: %{account: %{type: :replace, value: "[ACCOUNT]"}}] ++ opts)

    true = String.ends_with?(result.text, "about [ACCOUNT] on Friday.")
    false = String.contains?(result.text, "AB-24-10293")

    phone = [profile: runtime, entities: [:phone], recognizers: [extension]]
    {:ok, %{text: "Call [PHONE] on Friday."}} = Obscura.redact("Call ext. 4321 on Friday.", phone)

    {:error, {:unknown_recognizer, :missing_rule}} =
      Obscura.analyze("Friday",
        profile: runtime,
        entities: [:phone],
        recognizers: [:missing_rule]
      )

    {:ok, []} = Obscura.analyze("202-555-0188", [built_ins: false] ++ phone)
    {:ok, [%{entity: :phone}]} = Obscura.analyze("202-555-0188", phone)
    IO.puts("#{profile} passed")
  after
    if profile == :efficient, do: Obscura.Spacy.Serving.stop(runtime.resources.spacy)
  end
end
