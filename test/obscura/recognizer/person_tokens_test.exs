defmodule Obscura.Recognizer.PersonTokensTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  @opts [profile: :fast, entities: [:person]]

  test "introductions stop at the name independently of the rest of the sentence" do
    for tail <- [
          "",
          ".",
          "!",
          "?",
          " and I work here",
          " while travelling",
          " — hello",
          "\nNext Line"
        ] do
      text = "My name is Maya Chen" <> tail

      assert {:ok, [%{text: "Maya Chen", metadata: %{pattern: :my_name}}]} =
               Obscura.analyze(text, @opts)

      assert {:ok, %{text: masked}} = Obscura.redact(text, @opts)
      assert masked == "My name is [REDACTED]" <> tail
    end
  end

  test "explicit personal evidence can outweigh an ambiguous surname" do
    for prefix <- ["My name is ", "Her full name is ", "Full Name: "] do
      assert {:ok, [%{text: "Jordan Bank"}]} = Obscura.analyze(prefix <> "Jordan Bank.", @opts)
    end

    for text <- [
          "Follow up with Jordan Bank.",
          "My name is North Ridge Bank.",
          "My name is Acme Inc.",
          "Full Name: City Hospital"
        ] do
      assert {:ok, []} = Obscura.analyze(text, @opts)
    end
  end

  test "a wrapped surname continues a name, a new heading or affiliation does not" do
    for gap <- ["\n", "\r\n", "  \n  "] do
      name = "Ana María" <> gap <> "García"
      assert {:ok, [%{text: ^name}]} = Obscura.analyze("My name is " <> name <> ".", @opts)

      assert {:ok, [%{text: "Ana María"}]} =
               Obscura.analyze("My name is Ana María" <> gap <> "Aurora LLC", @opts)
    end
  end

  test "speech, direct address and kinship work across changes in wording" do
    for {text, names} <- [
          {"Lena, could I speak to your manager?", ["Lena"]},
          {"Éva, would you check the schedule?", ["Éva"]},
          {"Nora Lee whispered to Jean-Luc.", ["Nora Lee", "Jean-Luc"]},
          {"My brother Ravi Patel lives on Oak Street.", ["Ravi Patel"]},
          {"Sofía’s sister arrived.", ["Sofía"]},
          {"Max began teaching in April.", ["Max"]}
        ] do
      assert {:ok, results} = Obscura.analyze(text, @opts)
      assert Enum.map(results, & &1.text) == names, text
    end
  end

  test "overlapping and distant context windows preserve original byte ranges" do
    gap = String.duplicate(" 📎 résumé ", 60)
    intro = "My name is\nAya Ito and her name is Ana María\nGarcía."
    text = gap <> intro <> gap <> "Lena, can you help?" <> gap
    assert {:ok, spans} = Obscura.analyze(text, @opts)
    assert Enum.map(spans, & &1.text) == ["Aya Ito", "Ana María\nGarcía", "Lena"]

    for span <- spans do
      assert binary_part(text, span.byte_start, span.byte_end - span.byte_start) == span.text
    end
  end

  test "headings and common non-person uses do not supply enough evidence" do
    for text <- [
          "Now, could you try again?",
          "A note on the age of consent.",
          "Product full name: Blue Sky",
          "Voiceover Text: \"Hello!\"",
          "**Heading:** \"Hello!\"",
          "Have you tried early April?"
        ] do
      assert {:ok, []} = Obscura.analyze(text, @opts), text
    end
  end

  test "redacts the name and email separately in text and nested values" do
    text = "My name is Maya Chen and my email is maya@example.org."
    expected = "My name is [REDACTED] and my email is [EMAIL]."
    assert {:ok, %{text: ^expected}} = Obscura.redact(text, profile: :fast)

    assert {:ok, %{data: %{notes: [^expected]}}} =
             Obscura.redact(%{notes: [text]}, profile: :fast)

    assert {:ok, %{text: "My name is Maya Chen and my email is [EMAIL]."}} =
             Obscura.redact(text, profile: :fast, entities: [:email])
  end

  property "different cues share the same name grammar and exact UTF-8 offsets" do
    check all(
            cue <-
              member_of([
                "MY NAME IS ",
                "Her name is ",
                "their full name is ",
                "assistant to ",
                "Follow up with ",
                "my partner’s name is ",
                "\n**Full Name:** "
              ]),
            name <-
              member_of([
                "Ada Lovelace",
                "Élodie Roy",
                "Noe\u0308l Dubois",
                "Ana de la Cruz",
                "Jean-Luc D’Arcy",
                "S. J. Lee",
                "Anika R.\r\nSingh",
                "Zoë van der Meer"
              ]),
            tail <-
              member_of([
                "",
                "!",
                " and",
                " Email: a@example.org",
                "\r\nPhone: 202-555-0188",
                " Jane.Doe@example.org",
                " Account ID: XY",
                " API Key: XY",
                " DOB: 1977"
              ])
          ) do
      prefix = "📋 Résumé " <> cue
      text = prefix <> name <> tail
      assert {:ok, [[span]]} = Obscura.analyze_many([text], [include_text: false] ++ @opts)
      assert span.text == nil
      assert {span.byte_start, span.byte_end} == {byte_size(prefix), byte_size(prefix <> name)}
      assert {:ok, %{text: result}} = Obscura.redact(text, @opts)
      assert result == prefix <> "[REDACTED]" <> tail
    end
  end

  test "rejects ambiguous labels, placeholders, incomplete names and business suffixes" do
    for text <- [
          "Maya Chen called yesterday.",
          "Company name: Maya Chen",
          "Name: Blue Sky",
          "My name is Not Available.",
          "My name is Customer Support.",
          "Follow up with North Ridge Bank",
          "His name is Acme LLC",
          "Full name: Q. R.",
          "assistant to Sean de la",
          "My name is Jane.Doe@example.org",
          "My name is jane@example.org",
          "My name is Alice123"
        ] do
      assert {:ok, []} = Obscura.analyze(text, @opts), text
    end

    assert {:ok, [%{text: "Alex Bank Smith"}]} =
             Obscura.analyze("His name is Alex Bank Smith.", @opts)
  end

  test "a full-name field keeps undotted prefixes and separates verified titles" do
    for prefix <- ["Full name: ", "- Full Name: ", "**Full Name:** "] do
      assert {:ok, [%{text: "Dr Maya Chen"}]} = Obscura.analyze(prefix <> "Dr Maya Chen", @opts)
      assert {:ok, [%{text: "Maya Chen"}]} = Obscura.analyze(prefix <> "Dr. Maya Chen", @opts)
    end
  end

  test "titles, multiple introductions and arbitrary suffix bytes keep independent spans" do
    text = "My name is Dr. Maya Chen, her name is Léa Roy and everyone calls me Mia."
    assert {:ok, spans} = Obscura.analyze(text, @opts)
    assert Enum.map(spans, & &1.text) == ["Maya Chen", "Léa Roy", "Mia"]

    for offset <- 0..3 do
      tail = String.duplicate(" ", offset) <> String.duplicate("🦦", 512)

      assert {:ok, [%{text: "Maya Chen"}]} =
               Obscura.analyze("My name is Maya Chen!" <> tail, @opts)
    end
  end
end
