defmodule Obscura.Profile.HybridLocationTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Recognizer.NER.{FakeServing, ModelRegistry}
  alias Obscura.Vault

  defmodule LocationReader do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, _context, options) do
      send(options.pid, {:location, value})
      {:ok, "[PLACE]"}
    end
  end

  defp options(profile, prefix, name, score, label \\ "LOC") do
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
      entities: [:location],
      ner: Keyword.put(model.policy, :label_map, model.label_map),
      include_text: false
    ] ++ resources
  end

  property "numbered postal context accepts only the model's location bytes" do
    check all(
            number <- integer(1..999_999),
            name <- member_of(["Linden Grove", "Cedar Mews", "São Félix", "O’Neill Gardens"]),
            prefix <- member_of(["", "📬 Ship to ", "Destinatário\n", "Route: "]),
            locality <-
              member_of([
                "New Orleans",
                "Madrid",
                "Boston 02108",
                "75001 Paris",
                "San José, CA 95110-1234",
                "Apt. 205",
                "Unit 3B",
                "STE #91"
              ]),
            confidence <- integer(920..959)
          ) do
      start = prefix <> Integer.to_string(number) <> " "
      ending = ", " <> locality <> " | email: test@example.org"
      text = start <> name <> ending
      score = confidence / 1000

      for profile <- [:balanced, :accurate] do
        opts = options(profile, start, name, score)
        assert {:ok, [span]} = Obscura.analyze(text, opts)
        assert span.entity == :location
        assert span.score == score
        assert span.metadata.context_source == :postal_layout
        assert span.text == nil
        assert {span.byte_start, span.byte_end} == {byte_size(start), byte_size(start <> name)}
        assert {:ok, redacted} = Obscura.redact(text, opts)
        assert redacted.text == start <> "[REDACTED]" <> ending
      end
    end
  end

  property "an embedded 'in' and unrelated numbers never supply postal context" do
    check all(
            name <- member_of(["Linden Grove", "Pine Vista", "King Hall"]),
            {prefix, ending} <-
              member_of([
                {"Meeting at ", ", Boston 02108"},
                {"Invoice: 42 ", ", Boston 02108"},
                {"Order: **42 ", ", Boston**"},
                {"item42 ", ", Boston 02108"},
                {"42 ", ", Boston won the game"},
                {"42 ", ", Boston\n02108"},
                {"42 ", ", Ticket 12345"},
                {"42 ", ", Boston 02108A"},
                {"42 ", ", Phone: 12345"},
                {"42 ", " | Boston 02108"}
              ])
          ) do
      for profile <- [:balanced, :accurate] do
        opts = options(profile, prefix, name, 0.93)
        assert {:ok, []} = Obscura.analyze(prefix <> name <> ending, opts)
      end
    end
  end

  property "a formatted address grants a location callback only the model span" do
    check all(
            marker <- member_of(["", "*", "**"]),
            number <- integer(1..999_999),
            city <- member_of(["New Orleans", "Cape Town", "Lyon"])
          ) do
      prefix = "📦 " <> marker <> Integer.to_string(number) <> " "
      name = "Cedar Mews"
      suffix = ", " <> city <> marker <> " | Email: team@example.org"
      text = prefix <> name <> suffix
      op = %{type: :custom, module: LocationReader, options: %{pid: self()}}

      for profile <- [:balanced, :accurate] do
        opts = options(profile, prefix, name, 0.94)
        policy = [entities: [:location, :email], operators: %{location: op}]
        assert {:ok, result} = Obscura.redact(text, Keyword.merge(opts, policy))
        assert result.text == prefix <> "[PLACE], " <> city <> marker <> " | Email: [REDACTED]"
        assert_received {:location, ^name}
        refute_received {:location, _}
      end
    end
  end

  test "postal evidence respects thresholds, context limits, scope and allow lists" do
    prefix = "37 "
    name = "Cedar Mews"
    text = prefix <> name <> ", Boston 02108"

    for profile <- [:balanced, :accurate] do
      opts = options(profile, prefix, name, 0.93)
      assert {:ok, [[span]]} = Obscura.analyze_many([text], opts)
      assert span.metadata.context_source == :postal_layout
      assert {:ok, []} = Obscura.analyze(text, options(profile, prefix, name, 0.919))
      assert {:ok, []} = Obscura.analyze(text, options(profile, prefix, name, 0.99, "FAC"))

      for override <- [
            [context_prefix_count: 0],
            [context_suffix_count: 1],
            [score_threshold: 0.95],
            [context_policies: %{location: %{require_context_below: 0.99}}],
            [entities: [:email]],
            [allow_list: [%{entity: :location, values: [name]}]]
          ] do
        assert {:ok, []} = Obscura.analyze(text, Keyword.merge(opts, override))
      end
    end
  end

  property "a split house number or a unit and street corroborate only the predicted name" do
    check all(
            unit <- integer(1..999),
            house <- integer(1..9999),
            street <- member_of(["Willow Road", "Rue Étoile Circle", "O’Neill Way"]),
            town <- member_of(["West Haven", "São José", "München"]),
            ending <- member_of(["", ".", "\nMore", " | Other"])
          ) do
      for profile <- [:balanced, :accurate],
          {prefix, name, suffix, label, score} <- [
            {"📝 #{unit}/#{house} ", street, ", #{town}" <> ending, "FAC", 0.98},
            {"📍 Unit #{unit}, #{street}, ", town, ending, "LOC", 0.93}
          ] do
        opts = options(profile, prefix, name, score, label)
        assert_location_reader(prefix, name, suffix, opts, :postal_layout)

        assert {:ok, []} =
                 Obscura.analyze(prefix <> name <> suffix, [context_prefix_count: 1] ++ opts)
      end
    end
  end

  property "transit context preserves the article, delimiters and adjacent fields" do
    check all(
            approach <- member_of(["At ", "🚋 From ", "Wait near ", "Outside "]),
            article <- member_of(["the ", "", "The "]),
            name <-
              member_of(["São Félix Bus Station", "Central Rail Terminal", "O’Neil Tram Stop"]),
            suffix <- member_of([".", ", platform 4", " today", "\r\nPIN: 1234"])
          ) do
      for profile <- [:balanced, :accurate] do
        opts = options(profile, approach, article <> name, 0.98, "FAC")
        assert_location_reader(approach <> article, name, suffix, opts, :transit_layout)

        allowed = [allow_list: [%{entity: :location, values: [name]}]]
        assert {:ok, []} = Obscura.analyze(approach <> article <> name <> suffix, allowed ++ opts)
      end
    end
  end

  property "unrelated identifiers and organization names cannot grant location access" do
    check all(
            number <- integer(1..999),
            {prefix, name, suffix, label} <-
              member_of([
                {"Patient visiting ", "Hospital Santa Clara", ".", "FAC"},
                {"Funds sent to ", "Linden Bank", ".", "FAC"},
                {"Ticket: #{number}/22 ", "Maple Road", ", Lyon", "FAC"},
                {"#{number}/22 ", "King College", ", Lyon", "FAC"},
                {"#{number}/22 ", "Maple Road", ", Lyon.example", "FAC"},
                {"Apt. #{number}, Elm Road, ", "Linden Bank", ".", "LOC"},
                {"Apt. #{number}, Cityscape, ", "West Heights", ".", "LOC"},
                {"Apt. #{number}, Elm Road,\n", "West Heights", ".", "LOC"},
                {"Created by ", "East Bus Station", ".", "FAC"},
                {"Near ", "East Bus Station", " Holdings", "FAC"},
                {"At ", "East Bus Station", "-owner", "FAC"},
                {"At\n", "East Bus Station", ".", "FAC"}
              ])
          ) do
      for profile <- [:balanced, :accurate] do
        opts = options(profile, prefix, name, if(label == "FAC", do: 0.99, else: 0.93), label)
        text = prefix <> name <> suffix
        assert {:ok, []} = Obscura.analyze(text, opts)
        assert {:ok, %{text: ^text}} = Obscura.redact(text, [operators: reader()] ++ opts)
        refute_received {:location, _}
      end
    end
  end

  property "a facility prediction cannot give a location reader an ordinary street name" do
    check all(
            number <- integer(1..9999),
            name <- member_of(["Oak Road", "Birch Lane", "Market Street"])
          ) do
      prefix = "Ship to #{number} "
      text = prefix <> name <> ", Boston"

      for profile <- [:balanced, :accurate] do
        opts = options(profile, prefix, name, 0.99, "FAC")
        assert {:ok, []} = Obscura.analyze(text, opts)
        policy = [entities: [:street_address, :location], operators: reader()]
        assert {:ok, result} = Obscura.redact(text, Keyword.merge(opts, policy))
        assert Enum.any?(result.items, &(&1.entity == :street_address))
        refute_received {:location, _}
      end
    end
  end

  test "transit evidence respects both the model and caller's gates" do
    prefix = "At the "
    name = "East Bus Station"
    text = prefix <> name

    for profile <- [:balanced, :accurate] do
      opts = options(profile, prefix, name, 0.98, "FAC")
      assert {:ok, [[span]]} = Obscura.analyze_many([text], opts)
      assert span.metadata.context_source == :transit_layout

      assert {:ok, []} = Obscura.analyze(text, options(profile, prefix, name, 0.969, "FAC"))

      for override <- [
            [context_prefix_count: 1],
            [score_threshold: 0.99],
            [context_policies: %{location: %{require_context_below: 0.999}}],
            [entities: [:email]]
          ] do
        assert {:ok, []} = Obscura.analyze(text, Keyword.merge(opts, override))
      end
    end
  end

  test "a transit vault stores only the name and ignores an ambiguous organization" do
    name = "North Loop Bus Station"
    prefix = "At the "

    for profile <- [:balanced, :accurate] do
      {:ok, vault} = Vault.Memory.start_link()
      ops = [operators: %{location: %{type: :pseudonymize, vault: vault}}]
      opts = options(profile, "At ", "the " <> name, 0.99, "FAC")
      text = prefix <> name <> ", PIN: 1234"
      assert {:ok, %{items: [item]} = result} = Obscura.redact(text, ops ++ opts)
      assert {:ok, %{value: ^name}} = Vault.lookup_token(vault, item.replacement)
      assert result.text == prefix <> item.replacement <> ", PIN: 1234"
      assert {:ok, ^text} = Obscura.rehydrate(result.text, vault: vault)

      opts = options(profile, "Visiting ", "Hospital São Félix", 0.99, "FAC")
      org = "Visiting Hospital São Félix."
      assert {:ok, %{items: [], text: ^org}} = Obscura.redact(org, ops ++ opts)
    end
  end

  defp reader do
    %{location: %{type: :custom, module: LocationReader, options: %{pid: self()}}}
  end

  defp assert_location_reader(prefix, name, suffix, opts, source) do
    text = prefix <> name <> suffix
    assert {:ok, [span]} = Obscura.analyze(text, opts)
    assert span.metadata.context_source == source
    assert span.text == nil
    assert {span.start, span.end} == {byte_size(prefix), byte_size(prefix <> name)}
    assert {span.byte_start, span.byte_end} == {span.start, span.end}
    assert {:ok, [visible]} = Obscura.analyze(text, Keyword.put(opts, :include_text, true))
    assert visible.text == name
    assert {:ok, result} = Obscura.redact(text, [operators: reader()] ++ opts)
    assert result.text == prefix <> "[PLACE]" <> suffix
    assert_received {:location, ^name}
    refute_received {:location, _}
  end
end
