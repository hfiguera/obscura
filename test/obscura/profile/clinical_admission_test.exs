defmodule Obscura.Profile.ClinicalAdmissionTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Recognizer.NER.{FakeServing, ModelRegistry}
  alias Obscura.Vault

  defmodule Reader do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, _context, %{pid: pid, entity: entity}) do
      send(pid, {:read, entity, value})
      {:ok, "[CARE]"}
    end
  end

  defp options(profile, prefix, name, label \\ "FAC", score \\ 0.979) do
    {:ok, model} = ModelRegistry.fetch(:tner_roberta_large_ontonotes5)

    serving =
      FakeServing.new([
        %{
          label: label,
          start: byte_size(prefix),
          end: byte_size(prefix <> name),
          offset_unit: :byte,
          score: score
        }
      ])

    resources =
      case profile do
        :balanced -> [serving: serving]
        :accurate -> [primary_serving: serving, location_serving: FakeServing.new([])]
      end

    [
      profile: profile,
      entities: [:organization, :location],
      ner: Keyword.put(model.policy, :label_map, model.label_map),
      include_text: false
    ] ++ resources
  end

  defp readers do
    Map.new([:organization, :location], fn entity ->
      {entity, %{type: :custom, module: Reader, options: %{pid: self(), entity: entity}}}
    end)
  end

  property "an inpatient admission confirms only the named provider for organization readers" do
    check all(
            before <-
              member_of([
                "📋 Patient was admitted to ",
                "She was hospitalised at the ",
                "Foi internada na ",
                "Ele foi internado no ",
                "Fue ingresado en el ",
                "Fue hospitalizada en "
              ]),
            provider <-
              member_of([
                "Hospital Santa Cruz",
                "Clínica São José",
                "Mercy Hospital",
                "Hospital Central de León",
                "O’Neil Medical Center",
                "Redwood Clinic"
              ]),
            tail <-
              member_of([".", " for treatment.", " para cirurgia.", ", ward 3", "\r\nPIN: 9876"]),
            {label, score} <- member_of([{"FAC", 0.971}, {"FAC", 0.999}, {"ORG", 0.985}])
          ) do
      text = before <> provider <> tail

      for profile <- [:balanced, :accurate] do
        opts = options(profile, before, provider, label, score)
        assert {:ok, [span]} = Obscura.analyze(text, opts)
        assert span.entity == :organization
        assert span.metadata.context_source == :clinical_admission
        assert span.metadata.model_label == label
        assert span.score == score
        assert span.text == nil

        assert {span.byte_start, span.byte_end} ==
                 {byte_size(before), byte_size(before <> provider)}

        assert {:ok, [[^span]]} = Obscura.analyze_many([text], opts)
        assert {:ok, result} = Obscura.redact(text, [operators: readers()] ++ opts)
        assert result.text == before <> "[CARE]" <> tail
        assert_received {:read, :organization, ^provider}
        refute_received {:read, _, _}
        assert {:ok, []} = Obscura.analyze(text, Keyword.put(opts, :entities, [:location]))

        assert {:ok, [%{entity: :organization}]} =
                 Obscura.analyze(text, Keyword.put(opts, :entities, [:organization]))
      end
    end
  end

  property "an institution name, an ambiguous visit or a broken boundary cannot authorize a reader" do
    check all(
            {prefix, name, tail} <-
              member_of([
                {"Visiting ", "Hospital São José", "."},
                {"The invoice was paid by ", "Willow Clinic", "."},
                {"Turn left near ", "Willow Hospital", "."},
                {"A visita ao ", "Hospital Central", "."},
                {"She was admitted to\n", "Willow Hospital", "."},
                {"She was admitted to ", "Willow Hospital", " Holdings"},
                {"She was admitted to ", "Willow Hospital", ".example"},
                {"She was admitted to ", "Willow Hospital", "-linked"},
                {"She was admitted to ", "Willow University", "."},
                {"She was admitted to ", "Hospital Road", "."},
                {"She was admitted to ", "Hospital Santa Cruz Phone", " : 555"},
                {"He was admitted to ", "Clinic", "."},
                {"He was admitted to ", "Hospital Santa Cruz\nPIN", "."},
                {"He was admitted to ", "Linden Bank", "."}
              ])
          ) do
      for profile <- [:balanced, :accurate] do
        text = prefix <> name <> tail
        opts = options(profile, prefix, name)
        assert {:ok, []} = Obscura.analyze(text, opts)
        assert {:ok, %{text: ^text}} = Obscura.redact(text, [operators: readers()] ++ opts)
        refute_received {:read, _, _}
      end
    end
  end

  test "respects model cutoffs, caller policy, allow lists and context limits" do
    prefix = "Patient was admitted to "
    name = "Oak Hospital"
    text = prefix <> name

    for profile <- [:balanced, :accurate] do
      opts = options(profile, prefix, name)
      assert {:ok, []} = Obscura.analyze(text, options(profile, prefix, name, "FAC", 0.969))
      assert {:ok, []} = Obscura.analyze(text, options(profile, prefix, name, "ORG", 0.979))

      for override <- [
            [context_prefix_count: 1],
            [context_boost: 0.0],
            [score_threshold: 0.99],
            [context_policies: %{organization: %{require_context_below: 0.999}}],
            [allow_list: [%{entity: :organization, values: [name]}]],
            [allow_list: [%{entity: :location, values: [name]}]],
            [entities: [:email]]
          ] do
        assert {:ok, []} = Obscura.analyze(text, Keyword.merge(opts, override))
      end
    end
  end

  property "Accurate isolates overlapping secondary locations at any organization confidence" do
    check all(
            score <- integer(980..1000),
            part <- member_of(["Willow", "Willow Hospital", "Hospital"])
          ) do
      prefix = "She was admitted to "
      name = "Willow Hospital"
      text = prefix <> name <> "."
      opts = options(:accurate, prefix, name, "ORG", score / 1000)
      {offset, size} = :binary.match(text, part)

      secondary =
        FakeServing.new([
          %{
            label: "LOC",
            start: offset,
            end: offset + size,
            offset_unit: :byte,
            score: 1.0
          }
        ])

      opts = Keyword.put(opts, :location_serving, secondary)

      for entities <- [[:location, :organization], [:location]] do
        opts = Keyword.merge(opts, entities: entities, operators: readers())
        assert {:ok, redacted} = Obscura.redact(text, opts)
        refute_received {:read, :location, _}

        if :organization in entities do
          assert redacted.text == prefix <> "[CARE]."
          assert_received {:read, :organization, ^name}
        else
          assert redacted.text == String.replace(text, part, "[REDACTED]")
        end
      end
    end
  end

  test "redaction forwards the caller's context policy and prefix limit before any operator reads" do
    prefix = "She was admitted to "
    name = "Willow Hospital"
    text = prefix <> name <> "."

    for profile <- [:balanced, :accurate] do
      opts = [operators: readers()] ++ options(profile, prefix, name)

      assert {:ok, %{data: %{note: "She was admitted to [CARE]."}}} =
               Obscura.redact(%{note: text}, opts)

      assert_received {:read, :organization, ^name}

      for restriction <- [
            [context_policies: %{organization: %{require_context_below: 0.999}}],
            [context_prefix_count: 1]
          ] do
        restricted = Keyword.merge(opts, restriction)
        assert {:ok, []} = Obscura.analyze(text, Keyword.delete(restricted, :operators))
        assert {:ok, %{text: ^text, items: []}} = Obscura.redact(text, restricted)

        assert {:ok, %{data: %{note: ^text}, items: []}} =
                 Obscura.redact(%{note: text}, restricted)

        refute_received {:read, _, _}
      end
    end
  end

  test "only the provider name enters the organization vault" do
    prefix = "Foi internada no "
    name = "Hospital Santa Cruz"
    text = prefix <> name <> ", PIN: 1234"

    for profile <- [:balanced, :accurate] do
      {:ok, vault} = Vault.Memory.start_link()
      ops = Map.put(readers(), :organization, %{type: :pseudonymize, vault: vault})

      assert {:ok, %{items: [item]} = result} =
               Obscura.redact(text, [operators: ops] ++ options(profile, prefix, name))

      assert {:ok, %{value: ^name}} = Vault.lookup_token(vault, item.replacement)
      refute_received {:read, _, _}
      assert {:ok, ^text} = Obscura.rehydrate(result.text, vault: vault)
    end
  end
end
