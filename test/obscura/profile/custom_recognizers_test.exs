defmodule Obscura.Profile.CustomRecognizersTest do
  use ExUnit.Case, async: true

  alias Obscura.Profile
  alias Obscura.Profile.Runtime
  alias Obscura.Recognizer.NER.FakeServing
  alias Obscura.Recognizer.PatternDefinition
  alias Obscura.Spacy.Serving

  defmodule Extension do
    @behaviour Obscura.Recognizer

    def name, do: :extension
    def supported_entities, do: [:phone]

    def analyze(text, opts) do
      send(Keyword.fetch!(opts, :owner), {:extension, text})
      []
    end
  end

  defp pattern(name, entity, regex) do
    PatternDefinition.new!(
      name: name,
      entity: entity,
      patterns: [%{name: name, regex: regex, score: 0.99}]
    )
  end

  defp account, do: pattern(:internal_account, :account, ~r/\bAB-[0-9]{2}-[0-9]{5}\b/)

  defp assert_validation_calls(values) do
    for value <- values do
      assert_received {:invalidate, ^value}
      assert_received {:validate, ^value}
    end

    refute_received {:invalidate, _}
    refute_received {:validate, _}
  end

  defp configurations(:fast) do
    {:ok, runtime} = Profile.prepare(:fast)
    [[profile: :fast], [profile: runtime]]
  end

  defp configurations(:efficient) do
    # These requests exclude person and location. No native worker should run.
    opts = [profile: :efficient, spacy_serving: self()]
    {:ok, defaults} = Profile.configure_options(opts)

    runtime = %Runtime{
      profile: :efficient,
      implementation_profile: :deterministic_plus,
      resources: %{spacy: self()},
      analyzer_options: defaults,
      prepared_at: DateTime.utc_now()
    }

    [opts, [profile: runtime]]
  end

  defp configurations(profile) when profile in [:balanced, :accurate] do
    primary =
      FakeServing.new(%{
        "Alice AB-24-10293" => [%{label: "PERSON", start: 0, end: 5, score: 0.99}]
      })

    location =
      FakeServing.new(%{
        "Denver AB-24-10293" => [%{label: "LOC", start: 0, end: 6, score: 0.999}]
      })

    {:ok, runtime} =
      Runtime.build(profile,
        ner_serving_builder: fn opts ->
          case Keyword.fetch!(opts, :model) do
            :tner_roberta_large_ontonotes5 -> {:ok, primary}
            :jean_baptiste_roberta_large_ner_english -> {:ok, location}
          end
        end
      )

    direct =
      case profile do
        :balanced -> [profile: profile, serving: primary]
        :accurate -> [profile: profile, primary_serving: primary, location_serving: location]
      end

    [direct, Keyword.put(direct, :profile, Atom.to_string(profile)), [profile: runtime]]
  end

  for profile <- Profile.names() do
    describe "#{profile} with per-call recognizers" do
      test "redacts a custom entity alongside built-ins and keeps the day visible" do
        for opts <- configurations(unquote(profile)) do
          text = "Zoë: AB-24-10293 on Friday. Email me@example.org."

          rules = [
            entities: [:account, :email],
            recognizers: [account()],
            operators: %{account: %{type: :replace, value: "[ACCOUNT]"}}
          ]

          assert {:ok, result} = Obscura.redact(text, opts ++ rules)
          assert result.text == "Zoë: [ACCOUNT] on Friday. Email [REDACTED]."
          assert Enum.map(result.items, & &1.entity) == [:account, :email]

          assert {:error, {:unsupported_entities, [:account]}} =
                   Obscura.analyze(text, opts ++ [entities: [:account]])
        end
      end

      test "requires an adjacent label alongside built-ins in direct and prepared profiles" do
        employee =
          PatternDefinition.new!(
            name: :staff,
            entity: :employee_id,
            patterns: [%{name: :number, regex: ~r/\b[0-9]{6}\b/u, score: 0.9}],
            context: ["employee id"],
            context_policy: [require_label: true]
          )

        text = "Employee ID: 483921, order: 672184, me@example.org"

        for opts <- configurations(unquote(profile)) do
          options = opts ++ [entities: [:employee_id, :email], recognizers: [employee]]
          assert {:ok, result} = Obscura.redact(text, options)
          assert result.text == "Employee ID: [REDACTED], order: 672184, [EMAIL]"
          assert Enum.map(result.items, & &1.entity) == [:employee_id, :email]

          assert {:ok, [[%{entity: :employee_id}, %{entity: :email}], []]} =
                   Obscura.analyze_many([text, "Order: 483921"], options)
        end
      end

      test "starts each labeled pattern at the value even when it could consume the label" do
        employee =
          PatternDefinition.new!(
            name: :staff,
            entity: :employee_id,
            patterns: [%{name: :number, regex: ~r/\b(?:[A-Z]{2}[ -])?[0-9]{6}\b/u, score: 0.9}],
            context: ["employee ID"],
            context_policy: [require_label: true]
          )

        for opts <- configurations(unquote(profile)),
            {label, value} <- [
              {"Employee ID ", "483921"},
              {"Employee ID: ", "483921"},
              {"Employee ID ", "HR-483921"},
              {"Employee ID ", "HR 483921"},
              {"Employee ID is ", "483921"},
              {"Employee ID IS ", "483921"},
              {"Employee ID is ", "HR 483921"},
              {"Employee ID is ", "IS 483921"}
            ] do
          prefix = "Zoë — " <> label
          text = prefix <> value <> ", order: 672184"
          options = opts ++ [entities: [:employee_id], recognizers: [employee]]
          assert {:ok, [hit]} = Obscura.analyze(text, options)
          assert hit.text == value
          assert hit.byte_start == byte_size(prefix)
          assert hit.byte_end == byte_size(prefix <> value)
          assert {:ok, [[^hit], []]} = Obscura.analyze_many([text, "Order: 483921"], options)
          assert {:ok, result} = Obscura.redact(text, options)
          assert result.text == prefix <> "[REDACTED], order: 672184"
        end
      end

      test "IS can be a required department prefix or the verb before a department" do
        for opts <- configurations(unquote(profile)), capture <- ["id", 1] do
          employee =
            PatternDefinition.new!(
              name: :staff,
              entity: :employee_id,
              patterns: [
                %{
                  name: :department,
                  regex: ~r/\b[A-Z]{2} (?<id>[0-9]{6})\b/u,
                  capture: capture,
                  score: 0.95
                }
              ],
              context: ["Employee ID"],
              context_policy: [require_label: true]
            )

          options = opts ++ [entities: [:employee_id], recognizers: [employee]]
          prefix = "Zoë — Employee ID IS "
          text = prefix <> "483921, order: 672184"
          assert {:ok, [hit]} = Obscura.analyze(text, options)
          assert hit.text == "483921"
          assert hit.byte_start == byte_size(prefix)
          assert hit.byte_end == byte_size(prefix) + 6
          assert {:ok, %{text: redacted}} = Obscura.redact(text, options)
          assert redacted == prefix <> "[REDACTED], order: 672184"

          verb = "Employee ID is IS 123456, Employee ID IS HR 654321"

          assert {:ok, [[^hit], [first, second], []]} =
                   Obscura.analyze_many(
                     [text, verb, "Employee ID is missing, order: IS 483921"],
                     options
                   )

          assert [first.text, second.text] == ["123456", "654321"]
          assert {:ok, result} = Obscura.redact(verb, options)
          assert result.text == "Employee ID is IS [REDACTED], Employee ID IS HR [REDACTED]"
        end
      end

      test "overlapping label retries validate each selected byte range once" do
        owner = self()
        text = "Employee ID is IS 483921"
        repeated = text <> ", " <> text

        for opts <- configurations(unquote(profile)),
            {regex, capture} <- [
              {~r/\b[A-Z]{2} (?<id>[0-9]{6})\b/u, "id"},
              {~r/\b(?:[A-Z]{2} )?([0-9]{6})\b/u, 1}
            ] do
          employee =
            PatternDefinition.new!(
              name: :staff,
              entity: :employee_id,
              patterns: [%{name: :department, regex: regex, capture: capture, score: 0.95}],
              context: ["Employee ID is", "Employee ID"],
              context_policy: [require_label: true],
              invalidate: fn value ->
                send(owner, {:invalidate, value})
                false
              end,
              validate: fn value ->
                send(owner, {:validate, value})
                true
              end
            )

          options = opts ++ [entities: [:employee_id], recognizers: [employee]]
          assert {:ok, %{text: "Employee ID is IS [REDACTED]"}} = Obscura.redact(text, options)
          assert_validation_calls(["483921"])

          assert {:ok, [[first, second], [first], []]} =
                   Obscura.analyze_many([repeated, text, "Order: IS 483921"], options)

          assert first.byte_start < second.byte_start

          assert_validation_calls(["483921", "483921", "483921"])
        end
      end

      test "an identifier can start with a separator character after a space" do
        ticket =
          PatternDefinition.new!(
            name: :ticket,
            entity: :ticket,
            patterns: [%{name: :ticket, regex: ~r/#[0-9]{6}\b/u, score: 0.9}],
            context: ["ticket"],
            context_policy: [require_label: true]
          )

        for opts <- configurations(unquote(profile)) do
          options = opts ++ [entities: [:ticket], recognizers: [ticket]]
          text = "Ticket #483921, order #672184"
          assert {:ok, [[hit], []]} = Obscura.analyze_many([text, "Order #483921"], options)
          assert hit.text == "#483921"
          assert {:ok, result} = Obscura.redact(text, options)
          assert result.text == "Ticket [REDACTED], order #672184"
        end
      end

      test "selects a named or numbered capture alongside built-ins in single and batch calls" do
        for opts <- configurations(unquote(profile)), capture <- ["value", 2] do
          employee =
            PatternDefinition.new!(
              name: :staff,
              entity: :employee_id,
              patterns: [
                %{
                  name: :row,
                  regex: ~r/(Employee ID): (?<value>[0-9]{6}); status=active/u,
                  capture: capture,
                  score: 0.95
                }
              ]
            )

          prefix = "Zoë — Employee ID: "
          text = prefix <> "483921; status=active, order: 672184, me@example.org"
          options = opts ++ [entities: [:employee_id, :email], recognizers: [employee]]
          assert {:ok, [hit, email]} = Obscura.analyze(text, options)
          assert hit.text == "483921"
          assert hit.byte_start == byte_size(prefix)
          assert hit.byte_end == byte_size(prefix) + 6
          assert hit.metadata.char_start == String.length(prefix)

          assert {:ok, [[^hit, ^email], []]} =
                   Obscura.analyze_many([text, "Employee ID: 483921; status=inactive"], options)

          assert {:ok, result} = Obscura.redact(text, options)
          assert result.text == prefix <> "[REDACTED]; status=active, order: 672184, [EMAIL]"
          assert [item, _] = result.items
          assert {item.source_byte_start, item.source_byte_end} == {hit.byte_start, hit.byte_end}
        end
      end

      test "anchors the full pattern after a required label and selects only its inner capture" do
        employee =
          PatternDefinition.new!(
            name: :staff,
            entity: :employee_id,
            patterns: [
              %{
                name: :department,
                regex: ~r/\b(?:[A-Z]{2}[ -])?(?<value>\d{6})\b/u,
                capture: "value",
                score: 0.95
              }
            ],
            context: ["Employee ID"],
            context_policy: [require_label: true]
          )

        for opts <- configurations(unquote(profile)) do
          options = opts ++ [entities: [:employee_id], recognizers: [employee]]
          text = "Employee ID 483921, Employee ID HR-672184, order: 483921"

          assert {:ok, [[first, second], []]} =
                   Obscura.analyze_many([text, "Order: HR-672184"], options)

          assert [first.text, second.text] == ["483921", "672184"]
          assert second.metadata.context_label == "Employee ID"
          assert {:ok, result} = Obscura.redact(text, options)
          assert result.text == "Employee ID [REDACTED], Employee ID HR-[REDACTED], order: 483921"
        end
      end

      test "extends a supported type in single and batch analysis" do
        extension = pattern(:internal_extension, :phone, ~r/\bext\. [0-9]{4}\b/)
        text = "Zoë: ext. 4321"

        for opts <- configurations(unquote(profile)) do
          options = opts ++ [entities: [:phone], recognizers: [extension]]
          assert {:ok, [match]} = Obscura.analyze(text, options)
          assert %{entity: :phone, text: "ext. 4321", byte_start: 6, byte_end: 15} = match
          assert {:ok, [[^match], []]} = Obscura.analyze_many([text, "Friday"], options)
          assert {:ok, %{text: "Zoë: [PHONE]"}} = Obscura.redact(text, options)
        end
      end

      test "runs module and pattern rules without re-enabling disabled built-ins" do
        text = "Call 202-555-0188 about AB-24-10293."

        for opts <- configurations(unquote(profile)) do
          options = [
            entities: [:phone, :account],
            built_ins: false,
            recognizers: [{Extension, owner: self()}, account()]
          ]

          assert {:ok, [%{entity: :account}]} = Obscura.analyze(text, opts ++ options)
          assert_received {:extension, ^text}
          refute_received {:extension, _}

          explicit = Keyword.put(options, :recognizers, [:default, account()])

          assert {:ok, [%{entity: :phone}, %{entity: :account}]} =
                   Obscura.analyze(text, opts ++ explicit)
        end
      end

      test "rejects an unknown recognizer even for a supported entity" do
        for opts <- configurations(unquote(profile)) do
          assert {:error, {:unknown_recognizer, :missing_rule}} =
                   Obscura.analyze(
                     "Friday",
                     opts ++ [entities: [:phone], recognizers: [:missing_rule]]
                   )
        end
      end
    end
  end

  test "custom rules preserve primary NER and the Accurate location fallback" do
    for {profile, entity, text} <- [
          {:balanced, :person, "Alice AB-24-10293"},
          {:accurate, :person, "Alice AB-24-10293"},
          {:accurate, :location, "Denver AB-24-10293"}
        ],
        opts <- configurations(profile) do
      options = opts ++ [entities: [entity, :account], recognizers: [account()]]
      assert {:ok, [%{entity: ^entity}, %{entity: :account}]} = Obscura.analyze(text, options)
    end
  end

  @tag :spacy_model
  test "the documented Efficient call hides the account and keeps Friday" do
    {:ok, runtime} = Profile.prepare(:efficient, offline: true)

    try do
      {:ok, profile} = Profile.fetch(:efficient)

      assert {:ok, result} =
               Obscura.redact("Please call about AB-24-10293 on Friday.",
                 profile: runtime,
                 entities: [:account | List.delete(profile.supported_entities, :date_time)],
                 recognizers: [account()],
                 operators: %{account: %{type: :replace, value: "[ACCOUNT]"}}
               )

      assert result.text == "Please call about [ACCOUNT] on Friday."
      assert [%{entity: :account}] = result.items
    after
      Serving.stop(runtime.resources.spacy)
    end
  end

  @tag :spacy_model
  test "Efficient keeps native predictions and custom matches on the original text" do
    {:ok, runtime} = Profile.prepare(:efficient, offline: true)

    try do
      for opts <- [
            [profile: runtime],
            [profile: :efficient, spacy_serving: runtime.resources.spacy]
          ] do
        options = opts ++ [entities: [:person, :account], recognizers: [account()]]
        text = "José García lives in São Paulo. Call about AB-24-10293 on Friday."

        assert {:ok,
                [
                  %{entity: :person, text: "José García", recognizer: :ner},
                  %{entity: :account, text: "AB-24-10293"}
                ]} =
                 Obscura.analyze(text, options)
      end
    after
      Serving.stop(runtime.resources.spacy)
    end
  end
end
