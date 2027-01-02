# Check scoping and reversible storage with real offline profiles.
alias Obscura.Recognizer.PatternDefinition
alias Obscura.Vault

for profile <- Obscura.Profile.names() do
  {:ok, runtime} = Obscura.Profile.prepare(profile, offline: true, emily_fallback: :raise)

  try do
    for capture <- ["id", 1] do
      rule =
        PatternDefinition.new!(
          name: :staff,
          entity: :employee_id,
          patterns: [
            %{name: :id, regex: ~r/HR-(?<id>[0-9]{6})\b/, capture: capture, score: 0.95}
          ],
          context: ["employee ID"],
          context_policy: [require_label: true]
        )

      input = "Zoë — Employee ID: HR-483921, order: HR-672184"
      opts = [profile: runtime, entities: [:employee_id], recognizers: [rule]]
      {:ok, [%{text: "483921"}] = hits} = Obscura.analyze(input, opts)
      {:ok, [^hits, []]} = Obscura.analyze_many([input, "Employee ID:\nHR-483921"], opts)

      {:ok, %{text: "Zoë — Employee ID: HR-[REDACTED], order: HR-672184"}} =
        Obscura.redact(input, opts)

      {:ok, vault} = Vault.Memory.start_link()
      ops = %{employee_id: %{type: :pseudonymize, vault: vault}}
      {:ok, result} = Obscura.redact(input, opts ++ [operators: ops])
      [item] = result.items
      {:ok, %{value: "483921"}} = Vault.lookup_token(vault, item.replacement)
      {:ok, ^input} = Obscura.rehydrate(result.text, vault: vault)
      GenServer.stop(vault)
    end

    IO.puts("#{profile} passed")
  after
    if profile == :efficient, do: Obscura.Spacy.Serving.stop(runtime.resources.spacy)
  end
end
