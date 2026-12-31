defmodule Obscura.Recognizer.BylineBoundaryTest do
  use ExUnit.Case, async: true

  alias Obscura.Recognizer.NER.FakeServing
  alias Obscura.Vault
  alias Obscura.Vault.Memory

  defmodule Reader do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, context, opts) do
      send(opts.pid, {:read, context.entity, value})
      {:ok, "[AUTHOR]"}
    end
  end

  defp reader, do: %{type: :custom, module: Reader, options: %{pid: self()}}

  @breaks ["\n", "\r\n", " \r\n  ", "\n\t"]
  @inline [" ", "   ", "\t", "\u00A0"]
  @emails ["Alex@example.com", "Alex.Smith+office@example.com", "Alex-Smith@example.co.uk"]

  test "person-only callbacks stop before a validated email even if the email rule is not requested" do
    for gap <- @inline ++ @breaks, email <- @emails do
      tail = gap <> email
      text = "Résumé by Maya Patel" <> tail
      opts = [profile: :fast, entities: [:person], operators: %{person: reader()}]
      assert {:ok, result} = Obscura.redact(text, opts)
      assert_received {:read, :person, "Maya Patel"}
      refute_received {:read, _, _}
      assert result.text == "Résumé by [AUTHOR]" <> tail
    end
  end

  test "field labels and affiliations do not enter the author span in a batch" do
    tails = [
      "Phone: 415-555-0132",
      "Email: Alex@example.com",
      "Mobile = 555-0100",
      "Contact: Alex",
      "Phone Number: 415-555-0132",
      "Email address: Alex@example.com",
      "Company: Example Group",
      "Address: 12 Oak Lane",
      "North Ridge Bank",
      "West End Research, LLC"
    ]

    for gap <- @breaks do
      texts = Enum.map(tails, &("Résumé by Zoë Patel" <> gap <> &1))

      assert {:ok, rows} =
               Obscura.analyze_many(texts,
                 profile: :fast,
                 entities: [:person],
                 include_text: false
               )

      assert length(rows) == length(texts)

      for {spans, text} <- Enum.zip(rows, texts) do
        assert [span] = spans
        assert span.metadata.pattern == :by_person
        assert span.text == nil

        assert {span.byte_start, span.byte_end - span.byte_start} ==
                 :binary.match(text, "Zoë Patel")
      end
    end
  end

  test "inline labels stay outside the author callback and the redacted span" do
    opts = [profile: :fast, entities: [:person], operators: %{person: reader()}]

    for gap <- @inline,
        field <- [
          "Phone: 415-555-0132",
          "Email: Jane.Smith@example.com",
          "Contact Email = Jane@example.com",
          "E-mail：Jane@example.com",
          "Contact: Alex",
          "Company: Example Group",
          "Email address: Jane@example.com",
          "Mobile Number: 415-555-0132"
        ] do
      text = "Résumé by Zoë Patel" <> gap <> field
      assert {:ok, result} = Obscura.redact(text, opts)
      assert_received {:read, :person, "Zoë Patel"}
      refute_received {:read, _, _}
      assert result.text == "Résumé by [AUTHOR]" <> gap <> field
    end
  end

  test "inline boundaries preserve a single author, complete names and company suffixes" do
    for name <- ["Maya", "Alex Bank Smith", "Ana María Cruz MD", "Riley Bank Jr", "John City"] do
      text = "Signed by " <> name <> " Phone: 415-555-0132"
      assert {:ok, [%{text: ^name}]} = Obscura.analyze(text, profile: :fast, entities: [:person])
    end

    for name <- ["North Ridge Bank", "Acme Company", "Acme Industries"] do
      text = "Written by " <> name <> " Email: Jane@example.com"

      assert {:ok, [%{entity: :organization, text: ^name}]} =
               Obscura.analyze(text, profile: :fast, entities: [:person, :organization])
    end
  end

  test "a field after a single author token does not expose that token" do
    assert {:ok, %{text: "Signed by [REDACTED]\nPhone: [PHONE]"}} =
             Obscura.redact("Signed by Maya\nPhone: 415-555-0132", profile: :fast)
  end

  test "a company on its own line keeps its own operator" do
    ops = %{person: reader(), organization: %{type: :replace, value: "[ORG]"}}

    for company <- ["North Ridge Bank", "Acme Industries", "West End Research, LLC"] do
      text = "Written by Maya Patel\n" <> company

      assert {:ok, %{text: "Written by [AUTHOR]\n[ORG]"}} =
               Obscura.redact(text, profile: :fast, operators: ops)

      assert_received {:read, :person, "Maya Patel"}
      refute_received {:read, _, _}
    end
  end

  test "structured redaction and supplied spans keep person and email values in separate vaults" do
    assert {:ok, people} = Memory.start_link()
    assert {:ok, emails} = Memory.start_link()

    ops = %{
      person: %{type: :pseudonymize, vault: people},
      email: %{type: :pseudonymize, vault: emails}
    }

    for gap <- [" ", "\t", "\r\n"],
        strategy <- [:presidio_like, :prefer_longer, :prefer_higher_confidence] do
      text = "Byline by Maya Patel" <> gap <> "Alex.Smith@example.com"
      opts = [profile: :fast, conflict_strategy: strategy]
      assert {:ok, spans} = Obscura.analyze(text, opts)
      assert {:ok, %{text: masked}} = Obscura.anonymize(text, spans, operators: ops)

      assert {:ok, %{data: %{note: ^masked}}} =
               Obscura.redact(%{note: text}, [operators: ops] ++ opts)

      assert "Byline by " <> tokens = masked
      [author, mail] = String.split(tokens, gap)
      assert {:ok, %{value: "Maya Patel"}} = Vault.lookup_token(people, author)
      assert {:ok, %{value: "Alex.Smith@example.com"}} = Vault.lookup_token(emails, mail)
    end
  end

  test "a real surname can wrap before a field or an email" do
    for gap <- @breaks,
        name <- [
          "Maya" <> gap <> "Patel",
          "Ana María" <> gap <> "Cruz",
          "João" <> gap <> "Mendes MD"
        ],
        next <- ["Alex@example.com", "Phone: 415-555-0132"] do
      text = "Signed by " <> name <> gap <> next

      assert {:ok, [%{entity: :person, text: ^name}]} =
               Obscura.analyze(text, profile: :fast, entities: [:person])
    end
  end

  test "a model cannot give the person operator a following email or its local part" do
    for gap <- ["\n", " ", "\t", " Email: ", " Contact Email: ", " E-mail = ", " Email address："] do
      assert_email_isolated(gap)
    end
  end

  defp assert_email_isolated(gap) do
    prefix = "Résumé by "
    name = "Maya Patel"
    email = "Jane@company.com"
    text = prefix <> name <> gap <> email
    offset = byte_size(prefix <> name <> gap)

    outputs =
      for {start, stop} <- [{byte_size(prefix), byte_size(text)}, {offset, offset + 4}] do
        %{label: "PER", start: start, end: stop, offset_unit: :byte, score: 0.99}
      end

    serving = FakeServing.new(outputs)

    for strategy <- [:presidio_like, :prefer_longer, :prefer_higher_confidence] do
      opts = [
        profile: :balanced,
        serving: serving,
        conflict_strategy: strategy,
        operators: %{person: reader(), email: %{type: :replace, value: "[MAIL]"}}
      ]

      assert {:ok, [%{text: "Maya Patel", byte_end: stop}]} =
               Obscura.analyze(
                 text,
                 [entities: [:person], score_threshold: 0.9] ++ Keyword.delete(opts, :operators)
               )

      assert stop == byte_size(prefix <> name)

      assert {:ok, result} =
               Obscura.redact(text, [entities: [:person]] ++ opts)

      assert result.text == "Résumé by [AUTHOR]" <> gap <> email
      assert_received {:read, :person, "Maya Patel"}
      refute_received {:read, _, _}
      assert {:ok, result} = Obscura.redact(text, opts)
      assert result.text == "Résumé by [AUTHOR]" <> gap <> "[MAIL]"
      assert_received {:read, :person, "Maya Patel"}
      refute_received {:read, _, _}
    end
  end

  test "a person-only vault cannot restore the email from a combined model prediction" do
    assert {:ok, people} = Memory.start_link()
    prefix = "Signed by "
    text = prefix <> "Maya Patel Jane.Smith@example.com"

    assert {:ok, result} =
             Obscura.redact(text,
               profile: :balanced,
               entities: [:person],
               serving: person_prediction(prefix, byte_size(text)),
               operators: %{person: %{type: :pseudonymize, vault: people}}
             )

    assert ["Signed", "by", author, "Jane.Smith@example.com"] = String.split(result.text)
    assert {:ok, %{value: "Maya Patel"}} = Vault.lookup_token(people, author)
  end

  test "model predictions ending inside a field label stop at the author" do
    prefix = "Signed by "
    name = "Maya Patel"

    for {label, value} <- [{"E-mail", "Alex@example.com"}, {"Phone", "415-555-0132"}] do
      field = " " <> label <> ": " <> value
      stop = byte_size(prefix <> name <> " " <> label)

      assert {:ok, result} =
               Obscura.redact(prefix <> name <> field,
                 profile: :balanced,
                 entities: [:person],
                 serving: person_prediction(prefix, stop),
                 operators: %{person: reader()}
               )

      assert result.text == prefix <> "[AUTHOR]" <> field
      assert_received {:read, :person, ^name}
      refute_received {:read, _, _}
    end
  end

  test "a later email does not shorten an unrelated model prediction" do
    prefix = "Signed by "
    name = "Ana María Cruz López"
    text = prefix <> name <> " at Jane@example.com"

    assert {:ok, result} =
             Obscura.redact(text,
               profile: :balanced,
               entities: [:person],
               serving: person_prediction(prefix, byte_size(prefix <> name)),
               operators: %{person: reader()}
             )

    assert result.text == "Signed by [AUTHOR] at Jane@example.com"
    assert_received {:read, :person, ^name}
    refute_received {:read, _, _}
  end

  test "a model extending past a labeled email cannot send the mixed value to a callback" do
    prefix = "Signed by "
    text = prefix <> "Maya Patel\r\nEmail: Jane@company.com, private note"

    opts = [
      profile: :balanced,
      serving: person_prediction(prefix, byte_size(text)),
      entities: [:person],
      operators: %{person: reader()}
    ]

    assert {:ok, masked} = Obscura.redact(text, opts)
    refute masked.text =~ "private note"
    refute masked.text =~ "Jane"
    assert_received {:read, :person, "Maya Patel"}
    refute_received {:read, :person, _}
  end

  defp person_prediction(prefix, stop) do
    FakeServing.new([
      %{label: "PER", start: byte_size(prefix), end: stop, offset_unit: :byte, score: 0.99}
    ])
  end
end
