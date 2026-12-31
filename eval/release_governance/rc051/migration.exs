# Run on 0.5.0 and 0.5.1 and compare the valid outputs.
data = %{custom: "synthetic"}
typo = Obscura.redact(data, field_policy: %{custom: :drop})
duplicate = Obscura.redact(data, telemetry: true, telemetry: false)

{:error, %{__struct__: Obscura.ConfigurationError, code: :unknown_option}} = typo
{:error, %{__struct__: Obscura.ConfigurationError, code: :duplicate_option}} = duplicate

{:ok, %{data: dropped}} = Obscura.redact(data, field_policies: %{custom: :drop})
true = dropped == %{}

for profile <- Obscura.Profile.names() do
  {:ok, runtime} = Obscura.Profile.prepare(profile, offline: true, emily_fallback: :raise)

  try do
    for text <- ["Please contact jane@example.com for details.", "Email jane@example.com"] do
      {:ok, result} = Obscura.redact(text, profile: runtime)
      false = String.contains?(result.text, "jane@example.com")
      IO.puts("#{profile} #{result.text}")
    end
  after
    if profile == :efficient, do: Obscura.Spacy.Serving.stop(runtime.resources.spacy)
  end
end
