defmodule Obscura.Recognizer.PersonBoundaryTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Recognizer.NER.FakeServing
  alias Obscura.Vault
  alias Obscura.Vault.Memory

  defmodule Reader do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, context, opts) do
      send(opts.pid, {:read, context.entity, value})
      {:ok, "[PERSON]"}
    end
  end

  @prefixes [
    "My name is ",
    "Their name is ",
    "Follow up with ",
    "assistant to ",
    "partner's name ",
    "Signed by ",
    "Dr. ",
    "Billing address: "
  ]
  @gaps [" ", "  ", "\t", "\n", "\r\n", " \r\n  "]
  @policies [:presidio_like, :prefer_longer, :prefer_higher_confidence]

  defp reader, do: %{type: :custom, module: Reader, options: %{pid: self()}}

  defp contact do
    gen all(
          prefix <- member_of(@prefixes),
          first <- member_of(["Maya", "Anne-Marie", "John"]),
          inner <- member_of([" ", "\n", "\r\n"]),
          last <- member_of(["Patel", "O'Neil", "Smith"]),
          gap <- member_of(@gaps),
          label <- member_of(["", "Email: ", "Contact Email = ", "E-mail：", "Email address: "]),
          local <- member_of(["Jane", "Alex-Smith", "Jane.Smith", "Maya.Patel+work"]),
          domain <- member_of(["company.com", "example.co.uk"]),
          policy <- member_of(@policies)
        ) do
      {"Résumé " <> prefix, first <> inner <> last, gap <> label, local <> "@" <> domain, policy}
    end
  end

  property "person-only callbacks and byte offsets stop before the next field" do
    check all({prefix, name, gap, email, policy} <- contact()) do
      text = prefix <> name <> gap <> email
      opts = [profile: :fast, entities: [:person], conflict_strategy: policy, include_text: false]

      assert {:ok, [[span]]} = Obscura.analyze_many([text], opts)
      assert span.text == nil
      assert {span.byte_start, span.byte_end} == {byte_size(prefix), byte_size(prefix <> name)}
      assert {:ok, masked} = Obscura.redact(text, [operators: %{person: reader()}] ++ opts)
      assert masked.text == prefix <> "[PERSON]" <> gap <> email
      assert_received {:read, :person, ^name}
      refute_received {:read, _, _}
    end
  end

  property "a label stays outside the person even when a model claims the label" do
    check all(
            prefix <- member_of(@prefixes),
            name <- member_of(["John City", "Alex Bank Smith", "Ana Cruz", "Anne-Marie O'Neil"]),
            gap <- member_of(@gaps),
            label <- member_of(["Phone", "Mobile Number", "Company", "Address", "Website"]),
            delimiter <- member_of([": ", " = ", "："]),
            policy <- member_of(@policies)
          ) do
      field = gap <> label <> delimiter <> "12345"
      text = prefix <> name <> field
      stop = byte_size(prefix <> name <> gap <> label)

      serving =
        FakeServing.new([
          %{label: "PER", start: byte_size(prefix), end: stop, offset_unit: :byte, score: 0.99}
        ])

      for profile <- [[profile: :fast], [profile: :balanced, serving: serving]] do
        opts = [entities: [:person], conflict_strategy: policy, operators: %{person: reader()}]
        assert {:ok, result} = Obscura.redact(text, profile ++ opts)
        assert result.text == prefix <> "[PERSON]" <> field
        assert_received {:read, :person, ^name}
        refute_received {:read, _, _}
      end
    end
  end

  property "person and email tokens restore exactly their own values in plain and structured input" do
    assert {:ok, people} = Memory.start_link()
    assert {:ok, emails} = Memory.start_link()

    ops = %{
      person: %{type: :pseudonymize, vault: people},
      email: %{type: :pseudonymize, vault: emails}
    }

    check all({prefix, name, gap, email, policy} <- contact()) do
      text = prefix <> name <> gap <> email

      opts = [
        profile: :fast,
        entities: [:person, :email],
        conflict_strategy: policy,
        include_text: false
      ]

      assert {:ok, spans} = Obscura.analyze(text, opts)
      assert {:ok, %{text: masked}} = Obscura.anonymize(text, spans, operators: ops)

      assert {:ok, %{data: %{note: ^masked}}} =
               Obscura.redact(%{note: text}, [operators: ops] ++ opts)

      [person, mail] = masked |> String.replace_prefix(prefix, "") |> String.split(gap)
      assert {:ok, %{value: ^name}} = Vault.lookup_token(people, person)
      assert {:ok, %{value: ^email}} = Vault.lookup_token(emails, mail)
    end
  end

  property "a confident model cannot assign an adjacent email or its local part to a person" do
    check all({prefix, name, gap, email, policy} <- contact()) do
      text = prefix <> name <> gap <> email
      start = byte_size(prefix <> name <> gap)
      {at, _} = :binary.match(text, "@")

      serving =
        FakeServing.new(
          for {a, b} <- [{byte_size(prefix), byte_size(text)}, {start, at}] do
            %{label: "PER", start: a, end: b, score: 0.99, offset_unit: :byte}
          end
        )

      opts = [
        profile: :balanced,
        serving: serving,
        conflict_strategy: policy,
        entities: [:person],
        score_threshold: 0.9,
        operators: %{person: reader()}
      ]

      assert {:ok, masked} = Obscura.redact(text, opts)
      assert masked.text == prefix <> "[PERSON]" <> gap <> email
      assert_received {:read, :person, ^name}
      refute_received {:read, _, _}
    end
  end

  test "new adjacent field labels stay outside the person callback and model span" do
    prefix = "My name is "
    name = "Maya Chen"

    for label <- ["Order ID", "Next Appointment", "Delivery Window", "Reservation Code"],
        delimiter <- [": ", " = ", "："] do
      field = " " <> label <> delimiter <> "Monday."
      text = prefix <> name <> field

      serving =
        FakeServing.new([
          %{
            label: "PER",
            start: byte_size(prefix),
            end: byte_size(prefix <> name <> " " <> label),
            score: 0.99,
            offset_unit: :byte
          }
        ])

      for profile <- [[profile: :fast], [profile: :balanced, serving: serving]] do
        opts = [entities: [:person], operators: %{person: reader()}]
        assert {:ok, result} = Obscura.redact(text, profile ++ opts)
        assert result.text == prefix <> "[PERSON]" <> field
        assert_received {:read, :person, ^name}
        refute_received {:read, _, _}
      end
    end
  end

  test "a form label does not shorten a model prediction ending before it" do
    name = "Dr. Ella Perry"
    prefix = "Full Name: "

    serving =
      FakeServing.new([
        %{
          label: "PER",
          start: byte_size(prefix),
          end: byte_size(prefix <> name),
          score: 0.99,
          offset_unit: :byte
        }
      ])

    for field <- ["", "\nDate of Birth: 1990-07-01", " Delivery Window: Monday"] do
      opts = [profile: :balanced, serving: serving, entities: [:person], score_threshold: 0.9]
      assert {:ok, [%{text: ^name}]} = Obscura.analyze(prefix <> name <> field, opts)
    end
  end

  test "unlabeled follow-up email stays outside a reversible person token" do
    assert {:ok, people} = Memory.start_link()
    ops = %{person: %{type: :pseudonymize, vault: people}}
    text = "Follow up with Maya Patel Jane.Smith@example.com"

    assert {:ok, result} =
             Obscura.redact(text, profile: :fast, entities: [:person], operators: ops)

    assert ["Follow", "up", "with", token, "Jane.Smith@example.com"] = String.split(result.text)
    assert {:ok, %{value: "Maya Patel"}} = Vault.lookup_token(people, token)
  end

  test "a model including a verified honorific does not give it to the person operator" do
    text = "Dr. Maya Patel Jane@example.com"

    for stop <- [byte_size("Dr. Maya Patel"), byte_size(text)] do
      serving =
        FakeServing.new([
          %{label: "PER", start: 0, end: stop, offset_unit: :byte, score: 0.99}
        ])

      assert {:ok, result} =
               Obscura.redact(text,
                 profile: :balanced,
                 serving: serving,
                 operators: %{
                   person: reader(),
                   title: %{type: :replace, value: "[TITLE]"},
                   email: %{type: :replace, value: "[EMAIL]"}
                 }
               )

      assert result.text == "[TITLE] [PERSON] [EMAIL]"
      assert_received {:read, :person, "Maya Patel"}
      refute_received {:read, _, _}
    end
  end

  test "unknown text beyond a contact stays protected and never reaches the reader" do
    prefix = "Follow up with "
    text = prefix <> "Maya Patel Email: Jane@example.com, private note"

    serving =
      FakeServing.new([
        %{
          label: "PER",
          start: byte_size(prefix),
          end: byte_size(text),
          offset_unit: :byte,
          score: 0.99
        }
      ])

    assert {:ok, result} =
             Obscura.redact(text,
               profile: :balanced,
               serving: serving,
               entities: [:person],
               operators: %{person: reader()}
             )

    refute result.text =~ "private note"
    refute result.text =~ "Jane"
    assert_received {:read, :person, "Maya Patel"}
    refute_received {:read, _, _}
  end

  test "a time, invalid domain or dialogue colon is not a validated email or field" do
    for tail <- ["@10:30", "@invalid..example", ": please call", " Email newsletter"] do
      text = "Follow up with Alex Bank Smith" <> tail

      assert {:ok, [%{text: "Alex Bank Smith"}]} =
               Obscura.analyze(text, profile: :fast, entities: [:person])
    end
  end
end
