defmodule Obscura.Profile.HybridRulesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Operator.Hash
  alias Obscura.Recognizer.NER.FakeServing
  alias Obscura.Vault
  alias Obscura.Vault.Memory

  defmodule PrivateField do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, context, options) do
      send(options.pid, {:private_field, context.entity, value})
      {:ok, "[PRIVATE]"}
    end
  end

  defp options(:fast), do: [profile: :fast]
  defp options(:balanced), do: [profile: :balanced, serving: FakeServing.new([])]

  defp options(:accurate) do
    [
      profile: :accurate,
      primary_serving: FakeServing.new([]),
      location_serving: FakeServing.new([])
    ]
  end

  defp model_options(profile, label, prefix, value) do
    serving =
      FakeServing.new([
        %{
          label: label,
          start: byte_size(prefix),
          end: byte_size(prefix <> value),
          offset_unit: :byte,
          score: 0.99
        }
      ])

    key = if profile == :balanced, do: :serving, else: :primary_serving
    Keyword.put(options(profile), key, serving)
  end

  test "hybrids use extended rules even when both models return no candidates" do
    cases = [
      {"Dr. Alice Smith", :title, "Dr."},
      {"Dr. Alice Smith", :person, "Alice Smith"},
      {"Where: Denver", :location, "Denver"},
      {"Call 33-12345678", :phone, "33-12345678"},
      {"Date: 2025-06-20", :date_time, "2025-06-20"},
      {"Address: 123 Oak Street", :street_address, "123 Oak Street"}
    ]

    for profile <- [:balanced, :accurate] do
      opts = options(profile)
      assert {:ok, batch} = Obscura.analyze_many(Enum.map(cases, &elem(&1, 0)), opts)

      for {{text, entity, value}, results} <- Enum.zip(cases, batch) do
        assert {:ok, ^results} = Obscura.analyze(text, opts)
        assert Enum.any?(results, &(&1.entity == entity and &1.text == value))
        assert {:ok, redacted} = Obscura.redact(text, opts)
        refute redacted.text =~ value
      end
    end
  end

  test "explicit entity scopes and allow lists apply to the extended rules" do
    text = "Dr. Alice Smith on 2025-06-20"

    for profile <- [:balanced, :accurate] do
      opts = options(profile) ++ [entities: [:date_time], include_text: false]
      assert {:ok, %{text: "Dr. Alice Smith on [REDACTED]"}} = Obscura.redact(text, opts)

      allowed = [%{entity: :date_time, values: ["2025-06-20"]}]

      assert {:ok, %{text: ^text, items: []}} =
               Obscura.redact(text, [allow_list: allowed] ++ opts)
    end
  end

  test "basic and historical profile defaults do not gain the extra rules" do
    for profile <- [
          :context,
          :hybrid_ner_tner_high_recall,
          :hybrid_ner_tner_jean_location
        ] do
      assert {:ok, []} =
               Obscura.analyze("Dr. Alice Smith on 2025-06-20",
                 profile: profile,
                 entities: [:person, :date_time, :title]
               )
    end
  end

  test "a titled name stops before the email on the next line" do
    for profile <- [:balanced, :accurate], newline <- ["\n", "\r\n"] do
      prefix = "Dr. Elizabeth Anderson" <> newline
      text = prefix <> "Bob.Smith@acme.co"
      opts = options(profile)
      assert {:ok, results} = Obscura.analyze(text, opts)
      assert [%{text: "Elizabeth Anderson"}] = Enum.filter(results, &(&1.entity == :person))

      for {operators, expected} <- [
            {%{phone: %{type: :mask}}, "[REDACTED] [REDACTED]" <> newline <> "[REDACTED]"},
            {%{default: %{type: :redact}}, " " <> newline}
          ] do
        assert {:ok, %{text: ^expected, items: [_, _, email]}} =
                 Obscura.redact(text, [operators: operators] ++ opts)

        assert email.entity == :email

        assert {email.source_byte_start, email.source_byte_end} ==
                 {byte_size(prefix), byte_size(text)}
      end
    end
  end

  test "email masks cover the whole email after a titled or billing name" do
    email = "Bob.Smith@example.com"
    mask = String.duplicate("*", String.length(email))

    for profile <- [:balanced, :accurate],
        sep <- [" ", "\t", "\n", "\r\n"],
        {label, replacement} <- [
          {"Dr. ", "[REDACTED] [REDACTED]"},
          {"Billing address: ", "Billing address: [REDACTED]"}
        ] do
      prefix = label <> "Elizabeth Anderson" <> sep
      text = prefix <> email
      opts = [operators: %{email: %{type: :mask}}] ++ options(profile)
      expected = replacement <> sep <> mask

      assert {:ok, %{text: ^expected, items: items}} = Obscura.redact(text, opts)
      assert %{entity: :email, operator: :mask} = item = List.last(items)

      assert {item.source_byte_start, item.source_byte_end} ==
               {byte_size(prefix), byte_size(text)}

      assert {:ok, %{data: %{note: ^expected}}} = Obscura.redact(%{note: text}, opts)
    end
  end

  test "fast protects a single billing name without consuming the following field" do
    for break <- ["\n", "\r\n"],
        {field, safe} <- [
          {"Email: alice@example.com", "Email: [EMAIL]"},
          {"Phone: 202-555-0188", "Phone: [PHONE]"},
          {"Address: 123 Oak Street", "Address: [REDACTED]"},
          {"City: Denver", "City: [REDACTED]"}
        ] do
      text = "Billing address: Alice" <> break <> field
      assert {:ok, result} = Obscura.redact(text, profile: :fast)
      assert result.text == "Billing address: [REDACTED]" <> break <> safe

      assert {:ok, [%{text: "Alice"}]} =
               Obscura.analyze(text, profile: :fast, entities: [:person])
    end
  end

  test "dotted email usernames stay reversible and distinct under default masks and hashes" do
    addresses = ["Alice.Smith@example.com", "Bobby.Jones@example.com"]

    for default <- [:mask, :hash, :replace] do
      assert {:ok, vault} = Memory.start_link()
      operators = %{default: %{type: default}, email: %{type: :pseudonymize}}
      opts = [profile: :fast, operators: operators, vault: vault]

      tokens =
        for address <- addresses do
          assert {:ok, %{text: token, items: [%{entity: :email}]}} = Obscura.redact(address, opts)
          assert {:ok, %{value: ^address}} = Vault.lookup_token(vault, token)
          assert {:ok, ^address} = Obscura.rehydrate(token, vault: vault)
          assert {:ok, %{data: %{note: ^token}}} = Obscura.redact(%{note: address}, opts)
          token
        end

      assert [first, second] = tokens
      refute first == second
    end
  end

  test "fast protects line-wrapped names without swallowing a following email or field" do
    for break <- ["\n", "\r\n"] do
      for {text, expected} <- [
            {"Dear Dr.#{break}Elizabeth Anderson,", "Dear [REDACTED]#{break}[REDACTED],"},
            {"Dear Dr. Elizabeth#{break}Anderson,", "Dear [REDACTED] [REDACTED],"},
            {"Dear Dr. Alice Mary#{break}Anderson,", "Dear [REDACTED] [REDACTED],"},
            {"Dr. Alice Mary#{break}Acme Industries",
             "[REDACTED] [REDACTED]#{break}Acme Industries"},
            {"Billing address: Mary#{break}Bob.Smith@example.com",
             "Billing address: [REDACTED]#{break}[EMAIL]"},
            {"Consulted Dr. Alice#{break}Smith yesterday.",
             "Consulted [REDACTED] [REDACTED] yesterday."},
            {"Dr. Alice#{break}Smith#{break}Bob.Smith@acme.co",
             "[REDACTED] [REDACTED]#{break}[EMAIL]"},
            {"Mr. Smith#{break}Buyer: pending", "[REDACTED] [REDACTED]#{break}Buyer: pending"}
          ] do
        assert {:ok, %{text: ^expected}} = Obscura.redact(text, profile: :fast)
      end
    end
  end

  test "fast keeps names before a colon, a time or a professional suffix" do
    for {text, expected} <- [
          {"Dr.\nSmith: Follow up", "[REDACTED]\n[REDACTED]: Follow up"},
          {"Attending: Dr.\r\nSmith: patient discharged.",
           "Attending: [REDACTED]\r\n[REDACTED]: patient discharged."},
          {"Dr. Alice\nSmith: please call.", "[REDACTED] [REDACTED]: please call."},
          {"Dear Dr.\n\nAlice Smith,", "Dear [REDACTED]\n\n[REDACTED],"},
          {"Dr. Smith@10:30", "[REDACTED] [REDACTED]@10:30"},
          {"Dr. Alice Smith@hospital", "[REDACTED] [REDACTED]@hospital"},
          {"Dr. Smith@invalid..example", "[REDACTED] [REDACTED]@invalid..example"},
          {"Dr. Alice Smith\nAnderson MD", "[REDACTED] [REDACTED] MD"},
          {"Dr. Michael James\r\nSmith PhD", "[REDACTED] [REDACTED] PhD"},
          {"Dr. Alice\nEmail: Bob.Smith@example.com", "[REDACTED] [REDACTED]\nEmail: [EMAIL]"}
        ] do
      assert {:ok, %{text: ^expected}} = Obscura.redact(text, profile: :fast)
    end
  end

  test "a wrapped surname stays protected before contact details and credentials" do
    for break <- ["\n", "\r\n"],
        {suffix, expected} <- [
          {"Watson Email: mary@example.com", " Email: [EMAIL]"},
          {"Watson Phone: 202-555-0188", " Phone: [PHONE]"},
          {"Watson Mary.Watson@example.com", " [EMAIL]"},
          {"Watson Company.Info@example.com", " [EMAIL]"},
          {"Watson MPH", " MPH"},
          {"García LÓPEZ", ""},
          {"García López", ""}
        ] do
      text = "Dr. Mary Jane" <> break <> suffix
      assert {:ok, result} = Obscura.redact(text, profile: :fast)
      assert result.text == "[REDACTED] [REDACTED]" <> expected
    end
  end

  test "an enclosing address cannot retain a deleted identifier in the vault" do
    for profile <- [:balanced, :accurate],
        {entity, label, secret} <- [
          {:us_ssn, " | SSN: ", "123-45-6789"},
          {:phone, " | Phone: ", "202-555-0188"},
          {:email, ", email: ", "alice@example.com"},
          {:credit_card, ", card: ", "4111 1111 1111 1111"}
        ] do
      assert {:ok, vault} = Memory.start_link()
      address = "123 Oak Street" <> label
      prefix = "Address: " <> address
      text = prefix <> secret
      operators = %{entity => %{type: :redact}, default: %{type: :pseudonymize}}
      opts = [operators: operators, vault: vault] ++ options(profile)

      assert {:ok, result} = Obscura.redact(text, opts)
      assert {:ok, ^prefix} = Obscura.rehydrate(result.text, vault: vault)

      assert {:error, {:value_not_found, :street_address}} =
               Vault.lookup_value(vault, :street_address, address <> secret)

      assert {:ok, %{data: %{note: safe}}} = Obscura.redact(%{note: text}, opts)
      assert {:ok, ^prefix} = Obscura.rehydrate(safe, vault: vault)
    end
  end

  test "a reversible address never stores a nested hashed, replaced or masked SSN" do
    address = "123 Oak Street | SSN: "
    secret = "123-45-6789"
    text = "Address: " <> address <> secret

    for profile <- [:balanced, :accurate],
        op <- [%{type: :hash}, %{type: :replace, value: "[SSN]"}, %{type: :mask}],
        policy <- [[], [conflict_strategy: :prefer_longer]] do
      assert {:ok, vault} = Memory.start_link()
      operators = %{default: %{type: :pseudonymize}, us_ssn: op}
      opts = [operators: operators, vault: vault] ++ policy ++ options(profile)

      assert {:ok, result} = Obscura.redact(text, opts)

      assert {:error, {:value_not_found, :street_address}} =
               Vault.lookup_value(vault, :street_address, address <> secret)

      assert [token, ssn] = result.items
      assert {:ok, %{value: ^address}} = Vault.lookup_token(vault, token.replacement)
      assert {ssn.entity, ssn.operator} == {:us_ssn, op.type}

      case op.type do
        :hash -> assert Hash.verify(secret, ssn.replacement)
        :replace -> assert ssn.replacement == "[SSN]"
        :mask -> assert ssn.replacement == "***********"
      end

      expected = "Address: " <> address <> ssn.replacement
      assert {:ok, ^expected} = Obscura.rehydrate(result.text, vault: vault)
      assert {:ok, %{data: %{note: safe}}} = Obscura.redact(%{note: text}, opts)
      assert {:ok, restored} = Obscura.rehydrate(safe, vault: vault)
      refute restored =~ secret
    end
  end

  test "the default replacement keeps a nested SSN out of an address token or mask" do
    address = "123 Oak Street | SSN: "
    secret = "123-45-6789"
    text = "Address: " <> address <> secret

    for profile <- [:balanced, :accurate],
        {defaults, placeholder} <- [
          {%{}, "[REDACTED]"},
          {%{default: %{type: :replace, value: "[PRIVATE]"}}, "[PRIVATE]"}
        ],
        policy <- [[], [conflict_strategy: :prefer_longer]] do
      assert {:ok, vault} = Memory.start_link()
      operators = Map.put(defaults, :street_address, %{type: :pseudonymize})
      opts = [vault: vault] ++ policy ++ options(profile)
      assert {:ok, result} = Obscura.redact(text, [operators: operators] ++ opts)

      assert {:error, {:value_not_found, :street_address}} =
               Vault.lookup_value(vault, :street_address, address <> secret)

      assert [token, %{entity: :us_ssn, replacement: ^placeholder}] = result.items
      assert {:ok, %{value: ^address}} = Vault.lookup_token(vault, token.replacement)
      expected = "Address: " <> address <> placeholder
      assert {:ok, ^expected} = Obscura.rehydrate(result.text, vault: vault)

      masks = Map.put(defaults, :street_address, %{type: :mask, keep_last: 4})
      masked = "Address: " <> String.duplicate("*", String.length(address)) <> placeholder
      assert {:ok, %{text: ^masked}} = Obscura.redact(text, [operators: masks] ++ opts)

      assert {:ok, %{data: %{note: ^masked}}} =
               Obscura.redact(%{note: text}, [operators: masks] ++ opts)
    end
  end

  test "address tokens keep the city but exclude independent identifiers after a comma" do
    assert {:ok, vault} = Memory.start_link()
    operators = %{street_address: %{type: :pseudonymize}}
    opts = [profile: :fast, operators: operators, vault: vault]

    for {suffix, expected} <- [
          {"Denver", "Denver"},
          {"email: alice@example.com", "email: [REDACTED]"},
          {"card: 4111 1111 1111 1111", "card: [REDACTED]"}
        ] do
      prefix = "Address: 123 Oak Street, "
      assert {:ok, result} = Obscura.redact(prefix <> suffix, opts)
      restored = prefix <> expected
      assert {:ok, ^restored} = Obscura.rehydrate(result.text, vault: vault)
    end

    explicit = Map.put(operators, :location, %{type: :replace, value: "[CITY]"})

    assert {:ok, result} =
             Obscura.redact(
               "Address: 123 Oak Street, Denver",
               Keyword.put(opts, :operators, explicit)
             )

    assert {:ok, "Address: 123 Oak Street, [CITY]"} = Obscura.rehydrate(result.text, vault: vault)
  end

  defp address_routes(entity) do
    [{:default, entity}, {:street_address, entity}, {:street_address, :default}]
  end

  test "nested identifiers go only to their assigned vault" do
    for profile <- [:balanced, :accurate],
        {entity, label, secret} <- [
          {:us_ssn, "SSN", "123-45-6789"},
          {:phone, "Phone", "202-555-0188"},
          {:credit_card, "Card", "4111 1111 1111 1111"},
          {:email, "Email", "alice@example.com"}
        ],
        {outer, inner} <- address_routes(entity),
        policy <- [[], [conflict_strategy: :prefer_longer]] do
      assert {:ok, addresses} = Memory.start_link()
      assert {:ok, restricted} = Memory.start_link()
      prefix = "123 Oak Street | #{label}: "
      text = "Address: " <> prefix <> secret

      operators = %{
        outer => %{type: :pseudonymize, vault: addresses},
        inner => %{type: :pseudonymize, vault: restricted}
      }

      opts = [operators: operators] ++ options(profile) ++ policy
      assert {:ok, result} = Obscura.redact(text, opts)

      assert {:error, {:value_not_found, :street_address}} =
               Vault.lookup_value(addresses, :street_address, prefix <> secret)

      assert [address, identifier] = result.items
      assert {:ok, %{value: ^prefix}} = Vault.lookup_token(addresses, address.replacement)

      assert {:ok, %{entity: ^entity, value: ^secret}} =
               Vault.lookup_token(restricted, identifier.replacement)

      assert {:ok, partial} = Obscura.rehydrate(result.text, vault: addresses)
      assert partial == "Address: " <> prefix <> identifier.replacement
      assert {:ok, ^text} = Obscura.rehydrate(partial, vault: restricted)
      assert {:ok, %{data: %{note: safe}}} = Obscura.redact(%{note: text}, opts)
      assert safe == result.text
    end
  end

  test "the callback receives the whole nested identifier and the vault receives only the prefix" do
    custom = %{type: :custom, module: PrivateField, options: %{pid: self()}}

    for profile <- [:balanced, :accurate],
        outer <- [:street_address, :default],
        {entity, label, secret} <- [
          {:us_ssn, "SSN", "123-45-6789"},
          {:phone, "Phone", "202-555-0188"}
        ],
        policy <- [[], [conflict_strategy: :prefer_longer]] do
      assert {:ok, vault} = Memory.start_link()
      prefix = "123 Oak Street | #{label}: "
      operators = %{outer => %{type: :pseudonymize}, entity => custom}
      opts = [operators: operators, vault: vault] ++ policy ++ options(profile)
      assert {:ok, result} = Obscura.redact("Address: " <> prefix <> secret, opts)
      assert_received {:private_field, ^entity, ^secret}
      refute_received {:private_field, _, _}
      assert [address, %{operator: :custom, replacement: "[PRIVATE]"}] = result.items
      assert {:ok, %{value: ^prefix}} = Vault.lookup_token(vault, address.replacement)
      assert {:ok, restored} = Obscura.rehydrate(result.text, vault: vault)
      assert restored == "Address: " <> prefix <> "[PRIVATE]"
    end
  end

  test "a partial address mask leaves separately detected identifiers to their callbacks" do
    custom = %{type: :custom, module: PrivateField, options: %{pid: self()}}

    for profile <- [:balanced, :accurate],
        {entity, label, secret} <- [
          {:us_ssn, "SSN", "123-45-6789"},
          {:phone, "Phone", "202-555-0188"},
          {:email, "Email", "alice@example.com"}
        ],
        policy <- [[], [conflict_strategy: :prefer_longer]] do
      prefix = "123 Oak Street | #{label}: "
      text = "Address: " <> prefix <> secret
      operators = %{entity => custom, street_address: %{type: :mask, keep_last: 4}}
      opts = [operators: operators, include_text: false] ++ policy ++ options(profile)
      expected = "Address: " <> String.duplicate("*", String.length(prefix)) <> "[PRIVATE]"

      assert {:ok, %{text: ^expected}} = Obscura.redact(text, opts)
      assert_received {:private_field, ^entity, ^secret}
      refute_received {:private_field, _, _}
      assert {:ok, %{data: %{note: ^expected}}} = Obscura.redact(%{note: text}, opts)
      assert_received {:private_field, ^entity, ^secret}
      refute_received {:private_field, _, _}
    end
  end

  test "a contact wrapping onto a new line stays entirely outside the address mask and vault" do
    for profile <- [:balanced, :accurate],
        name <- ["Jane\nDoe", "Alice\r\nSmith"],
        policy <- [
          [],
          [conflict_strategy: :prefer_longer],
          [conflict_strategy: :prefer_higher_confidence]
        ] do
      prefix = "Address: 123 Oak Street | Contact: "
      opts = model_options(profile, "PERSON", prefix, name) ++ policy
      assert_address_excludes(prefix, name, "", opts)
    end
  end

  test "a location in nearby prose is independent of the postal address" do
    for profile <- [:balanced, :accurate],
        {context, city, ending} <- [
          {". I grew up in ", "Lima", ""},
          {". She was born in ", "Paris", "."},
          {". Shipping to ", "London", "."},
          {" and my destination is ", "Denver", "."},
          {". Hometown - ", "London", ""},
          {". My previous address was in ", "Boston", "."}
        ] do
      prefix = "Address: 123 Oak Street" <> context
      opts = model_options(profile, "LOC", prefix, city)
      assert_address_excludes(prefix, city, ending, opts)
    end
  end

  defp assert_address_excludes(prefix, value, ending, opts) do
    text = prefix <> value <> ending
    assert {:ok, vault} = Memory.start_link()

    for op <- [%{type: :mask, keep_last: 4}, %{type: :pseudonymize}] do
      options = [operators: %{street_address: op}, vault: vault, include_text: false] ++ opts
      assert {:ok, result} = Obscura.redact(text, options)
      assert {:ok, %{data: %{note: safe}}} = Obscura.redact(%{note: text}, options)
      assert safe == result.text
      first = hd(String.split(value))
      refute safe =~ first

      assert Enum.any?(result.items, fn item ->
               item.operator == :replace and item.source_byte_start == byte_size(prefix) and
                 item.source_byte_end == byte_size(prefix <> value)
             end)

      for item <- result.items, item.operator == :pseudonymize do
        assert {:ok, entry} = Vault.lookup_token(vault, item.replacement)
        refute entry.value =~ first
      end

      if op.type == :pseudonymize do
        assert {:ok, restored} = Obscura.rehydrate(safe, vault: vault)
        assert restored == prefix <> "[REDACTED]" <> ending
      end
    end
  end

  test "genuine city matches stay in the address token across abbreviations and suite lines" do
    for {street, city, ending} <- [
          {"123 Oak Street, ", "New York", ""},
          {"123 Oak St., ", "St. Louis", ""},
          {"123 Oak Street\nSuite 4\n", "Denver", ", CO 80202"}
        ] do
      assert {:ok, vault} = Memory.start_link()
      prefix = "Address: " <> street
      text = prefix <> city <> ending
      operators = %{street_address: %{type: :pseudonymize}}
      opts = [operators: operators, vault: vault] ++ model_options(:balanced, "LOC", prefix, city)

      assert {:ok, %{items: [%{entity: :street_address}], text: safe}} =
               Obscura.redact(text, opts)

      assert {:ok, ^text} = Obscura.rehydrate(safe, vault: vault)
    end
  end

  test "an address callback cannot read an identifier using the default vault" do
    assert {:ok, vault} = Memory.start_link()
    custom = %{type: :custom, module: PrivateField, options: %{pid: self()}}
    operators = %{default: %{type: :pseudonymize}, street_address: custom}
    text = "Address: 123 Oak Street | SSN: 123-45-6789"
    opts = [operators: operators, vault: vault] ++ options(:accurate)
    assert {:ok, result} = Obscura.redact(text, opts)
    refute_received {:private_field, _, _}
    assert [%{operator: :replace}, %{entity: :us_ssn, replacement: token}] = result.items
    assert {:ok, %{value: "123-45-6789"}} = Vault.lookup_token(vault, token)
  end

  test "a model person matching the unit label uses the address mask unless explicitly routed" do
    text = "Address: 123 Oak Street, P.O. Box 4, Lima"
    opts = model_options(:balanced, "PER", "Address: 123 Oak Street, ", "P.O. Box")
    {:ok, vault} = Memory.start_link()
    token = %{type: :pseudonymize, vault: vault}
    ops = %{street_address: %{type: :mask, keep_last: 1}, default: token}

    assert {:ok, result} = Obscura.redact(text, [operators: ops] ++ opts)
    assert [%{entity: :street_address, operator: :mask}] = result.items
    assert {:ok, %{size: 0}} = Vault.info(vault)

    explicit = Map.put(ops, :person, token)
    assert {:ok, _} = Obscura.redact(text, [operators: explicit] ++ opts)
    assert {:ok, _} = Vault.lookup_value(vault, :person, "P.O. Box")
  end

  test "a model label covering two fields cannot redirect the address to the location callback" do
    text = "Address: 123 Oak Street | Where: Denver"
    opts = model_options(:balanced, "LOC", "Address: ", "123 Oak Street | Where: Denver")
    custom = %{type: :custom, module: PrivateField, options: %{pid: self()}}
    assert {:ok, vault} = Memory.start_link()
    ops = %{street_address: %{type: :pseudonymize}, location: custom}

    assert {:ok, result} = Obscura.redact(text, [operators: ops, vault: vault] ++ opts)
    assert_received {:private_field, :location, "Denver"}
    refute_received {:private_field, _, _}

    assert {:ok, "Address: 123 Oak Street | Where: [PRIVATE]"} =
             Obscura.rehydrate(result.text, vault: vault)

    # A model-only location still applies if the component rule didn't fire.
    plain = "Address: 123 Oak Street"
    model = model_options(:balanced, "LOC", "Address: ", "123 Oak Street")
    assert {:ok, spans} = Obscura.analyze(plain, [conflict_strategy: :none] ++ model)
    assert Enum.any?(spans, &(&1.entity == :location))
  end

  test "a model crossing a country delimiter cannot widen a reader or uncover the tail" do
    custom = %{type: :custom, module: PrivateField, options: %{pid: self()}}
    prefix = "Address: 846 Birch Road | Country: "
    tail = "France｜Passport：P10000746"
    input = prefix <> tail

    for profile <- [:balanced, :accurate],
        label <- ["LOC", "PERSON"],
        start <- ["Address: ", prefix],
        policy <- [:prefer_longer, :prefer_higher_confidence, :none] do
      model = binary_part(input, byte_size(start), byte_size(input) - byte_size(start))
      opts = model_options(profile, label, start, model)
      ops = %{street_address: %{type: :replace}, location: custom}

      assert {:ok, out} =
               Obscura.redact(input, [operators: ops, conflict_strategy: policy] ++ opts)

      assert_received {:private_field, :location, "France"}
      refute_received {:private_field, _, _}
      refute out.text =~ "P10000746"

      mask = %{ops | location: %{type: :mask, keep_last: 2}}

      assert {:ok, out} =
               Obscura.redact(input, [operators: mask, conflict_strategy: policy] ++ opts)

      assert out.text =~ "****ce"
      refute out.text =~ "46"
    end
  end

  test "a unit prefix inside a country does not suppress a complete model location" do
    prefix = "We arrived at Boston from "
    origin = "United Kingdom"

    for profile <- [:balanced, :accurate] do
      opts = [entities: [:location]] ++ model_options(profile, "LOC", prefix, origin)
      assert {:ok, spans} = Obscura.analyze(prefix <> origin, opts)
      assert Enum.any?(spans, &(&1.text == origin))
    end
  end

  test "a postcode-shaped access code is never part of the verified street" do
    {:ok, vault} = Memory.start_link()

    for profile <- [:fast, :balanced, :accurate],
        {label, code} <- [
          {"Lockbox", "4523"},
          {"Door Code", "81726"},
          {"Key Safe", "16092"},
          {"Keypad", "4523"},
          {"Unknown", "625748"}
        ] do
      text = "Postal address: 42 Oak Street, #{label} #{code}"
      assert_only_field(text, :street_address, "42 Oak Street", code, options(profile), vault)
    end
  end

  test "two unmarked lines of words are protected without treating both as a name" do
    for tail <- ["Recovery Tulip", "Paris France", "García López"] do
      text = "Dr. Jane Smith\n" <> tail
      custom = %{type: :custom, module: PrivateField, options: %{pid: self()}}

      for result <- field_results(text, :person, options(:fast), custom) do
        refute result.text =~ tail
        refute result.text =~ "Jane Smith"
      end

      refute_received {:private_field, _, _}
    end
  end

  test "the locality before a standalone postcode excludes earlier names and units" do
    {:ok, vault} = Memory.start_link()

    for extra <- [[], [entities: [:location]]],
        field <- ["Jane Smith", "Apartment B", "Unit 12345"] do
      text = "Address: 42 Oak Street, #{field}, Denver, 80203"
      assert_only_field(text, :location, "Denver", field, extra ++ options(:fast), vault)
    end
  end

  test "a wrapped credential stays out of person callbacks, tokens, hashes and masks" do
    {:ok, vault} = Memory.start_link()

    for profile <- [:fast, :balanced, :accurate],
        prefix <- ["Dr. ", "Billing address: "] do
      text = prefix <> "Jane Smith\nPasscode Ruby"
      assert_only_field(text, :person, "Jane Smith", "Ruby", options(profile), vault)
    end
  end

  property "a credential boundary constrains the street and name readers even across lines" do
    check all(
            label <- member_of(["Lockbox", "Key Safe", "Gate Code", "Door Code", "Room Code"]),
            code <- integer(1000..999_999),
            prefix <- member_of(["Dr. ", "Billing address: "]),
            key <- member_of(["Passcode", "Password", "Username"]),
            secret <- member_of(["Ruby", "Orchid", "JSMITH"]),
            br <- member_of(["\r", "\n", "\r\n  "]),
            profile <- member_of([:balanced, :accurate]),
            model <- member_of([:none, :all, :suffix])
          ) do
      text = "Postal address: 42 Oak Street, #{label} #{code}"

      assert_field_callbacks(
        text,
        :street_address,
        "42 Oak Street",
        to_string(code),
        options(:fast)
      )

      part = "Jane Smith" <> br <> key <> " "

      opts =
        case model do
          :none -> options(profile)
          :all -> model_options(profile, "PERSON", prefix, part <> secret)
          :suffix -> model_options(profile, "PERSON", prefix <> part, secret)
        end

      assert_field_callbacks(prefix <> part <> secret, :person, "Jane Smith", secret, opts)
    end
  end

  property "postal readers only receive the city next to the postcode or region" do
    check all(
            extra <-
              member_of(["Unit 12345", "Suite B", "Alex Kerr", "María López", "Apartment B"]),
            city <- member_of(["San José", "Denver", "Montréal"]),
            state <- member_of(["", ", CO", ", QC"]),
            zip <- integer(10_000..99_999),
            filter <- member_of([[], [entities: [:location]]])
          ) do
      input = "Address: 42 Oak Street, #{extra}, #{city}#{state}, #{zip}"
      assert_field_callbacks(input, :location, city, extra, filter ++ options(:fast))
    end
  end

  test "postal contact blocks isolate the name before routing it to any person operator" do
    {:ok, vault} = Memory.start_link()

    for profile <- [:fast, :balanced, :accurate] do
      text = "Jane Smith | Passport: K74200000\n\n42 Oak Street"
      assert_only_field(text, :person, "Jane Smith", "K74200000", options(profile), vault)
    end
  end

  test "unparsed access instructions stay outside the verified street across profiles" do
    {:ok, vault} = Memory.start_link()

    for profile <- [:fast, :balanced, :accurate],
        tail <- [" - Door code 81726", " Lockbox 81726", " / Key safe 81726"] do
      text = "Postal address: 42 Oak Street" <> tail
      assert_only_field(text, :street_address, "42 Oak Street", "81726", options(profile), vault)
    end
  end

  property "a postal name does not grant person readers access to a neighboring identifier" do
    check all(
            profile <- member_of([:balanced, :accurate]),
            name <- member_of(["María López", "Jane Smith", "Alex Kerr"]),
            sep <- member_of([" | ", " ; ", "｜", "；"]),
            secret <- integer(10_000..99_999),
            model <- member_of([:none, :all, :suffix])
          ) do
      key = name <> sep <> "Passport: "
      value = "K74#{secret}"
      line = key <> value
      text = line <> "\n\n42 Oak Street"

      opts =
        case model do
          :none -> options(profile)
          :all -> model_options(profile, "PERSON", "", line)
          :suffix -> model_options(profile, "PERSON", key, value)
        end

      assert_field_callbacks(text, :person, name, value, opts)
    end
  end

  property "adding an inline city cannot reopen an unparsed street tail" do
    check all(
            street <- member_of(["42 Oak Street", "42 Érable Lane", "42 Iris Road"]),
            label <- member_of(["Door code", "Room code", "Key safe", "Lockbox", "Unrecognized"]),
            separator <- member_of([" - ", " / ", " ", " — "]),
            code <- integer(10_000..99_999),
            ending <- member_of(["", ", Denver", ", Montréal | Country: Canada"])
          ) do
      secret = to_string(code)
      text = "Postal address: " <> street <> separator <> label <> " " <> secret <> ending
      assert_field_callbacks(text, :street_address, street, secret, options(:fast))
    end
  end

  defp assert_only_field(text, entity, value, secret, opts, vault) do
    assert_field_callbacks(text, entity, value, secret, opts)

    :ok = Vault.clear(vault)

    for op <- [%{type: :pseudonymize, vault: vault}, %{type: :mask, keep_last: 4}, %{type: :hash}],
        result <- field_results(text, entity, opts, op) do
      assert [%{replacement: replacement} = item] =
               Enum.filter(result.items, &(&1.operator == op.type))

      assert binary_part(
               text,
               item.source_byte_start,
               item.source_byte_end - item.source_byte_start
             ) == value

      case op.type do
        :hash ->
          assert Hash.verify(value, replacement)

        :mask ->
          refute result.text =~ String.slice(secret, -4..-1)

        :pseudonymize ->
          assert {:ok, %{value: ^value}} = Vault.lookup_token(vault, replacement)
          assert {:ok, restored} = Obscura.rehydrate(result.text, vault: vault)
          refute restored =~ secret
      end
    end

    assert {:ok, %{size: 1}} = Vault.info(vault)
  end

  defp assert_field_callbacks(text, entity, value, secret, opts) do
    custom = %{type: :custom, module: PrivateField, options: %{pid: self()}}

    results = field_results(text, entity, opts, custom)
    # The structured call returns the same text as the direct call.
    assert_received {:private_field, ^entity, ^value}

    for result <- results do
      assert_received {:private_field, ^entity, ^value}
      refute result.text =~ secret
    end

    refute_received {:private_field, _, _}
  end

  defp field_results(text, entity, opts, op) do
    opts = [include_text: false] ++ opts
    ops = [operators: %{entity => op}]
    assert {:ok, direct} = Obscura.redact(text, ops ++ opts)
    assert {:ok, %{data: %{note: structured}}} = Obscura.redact(%{note: text}, ops ++ opts)
    if op.type != :hash, do: assert(structured == direct.text)
    assert {:ok, spans} = Obscura.analyze(text, opts)
    assert {:ok, [batch]} = Obscura.analyze_many([text], opts)
    assert {:ok, staged} = Obscura.anonymize(text, spans, ops)
    assert {:ok, batched} = Obscura.anonymize(text, batch, ops)
    [direct, staged, batched]
  end

  test "legacy address templates keep credentials out of location and street operators" do
    {:ok, vault} = Memory.start_link()

    cases = [
      {"Jane lives at 42 Oak Street, Denver | Passport: K74200000", :location, ["Denver"]},
      {"Jane lives at 42 Oak Street | Passport: K74200000, Denver", :street_address,
       ["42", "Oak Street"]},
      {"Here's Jane's address:\n42 Oak Street\nPassport: K74200000", :street_address,
       ["42 Oak Street"]},
      {"What is your address? It is 42 Oak Street | Passport: K74200000", :street_address,
       ["42 Oak Street"]},
      {"Jane Smith\nAcme Inc\n42 Oak Street\nPassport: K74200000\nMobile: 202-555-0188",
       :street_address, ["42 Oak Street"]}
    ]

    for profile <- [:fast, :balanced, :accurate], {text, entity, expected} <- cases do
      opts = [include_text: false, entities: [entity]] ++ options(profile)
      assert {:ok, spans} = Obscura.analyze(text, opts)
      assert {:ok, [batch]} = Obscura.analyze_many([text], opts)

      for config <- [
            %{type: :custom, module: PrivateField, options: %{pid: self()}},
            %{type: :pseudonymize, vault: vault},
            %{type: :mask, keep_last: 4},
            %{type: :hash}
          ] do
        :ok = Vault.clear(vault)
        ops = [operators: %{entity => config}]
        assert {:ok, direct} = Obscura.redact(text, ops ++ opts)
        assert {:ok, staged} = Obscura.anonymize(text, spans, ops)
        assert {:ok, batched} = Obscura.anonymize(text, batch, ops)

        for result <- [direct, staged, batched] do
          actual =
            for item <- result.items, item.operator == config.type do
              value =
                binary_part(
                  text,
                  item.source_byte_start,
                  item.source_byte_end - item.source_byte_start
                )

              if config.type == :custom, do: assert_received({:private_field, ^entity, ^value})
              if config.type == :hash, do: assert(Hash.verify(value, item.replacement))

              if config.type == :pseudonymize,
                do: assert({:ok, %{value: ^value}} = Vault.lookup_token(vault, item.replacement))

              value
            end

          assert actual == expected
          {first, size} = :binary.match(text, "K74200000")

          assert Enum.any?(
                   result.items,
                   &(&1.operator == :replace and &1.source_byte_start <= first and
                       &1.source_byte_end >= first + size)
                 )
        end

        refute_received {:private_field, _, _}
      end
    end
  end

  property "a model cannot reclaim a legacy city's neighbor or a personal field" do
    check all(
            profile <- member_of([:balanced, :accurate]),
            prefix <-
              member_of(["Jane lives at 42 Oak Street, ", "Address: 42 Oak Street | Country: "]),
            city <- member_of(["Canada", "Montréal", "São Paulo"]),
            tail <-
              member_of([
                " | Passport: K74200000",
                " Full Name Jane Smith",
                " Secret Phrase amber green"
              ]),
            whole? <- boolean()
          ) do
      text = prefix <> city <> tail
      start = if whole?, do: prefix, else: prefix <> city <> " "
      prediction = binary_part(text, byte_size(start), byte_size(text) - byte_size(start))
      opts = model_options(profile, "LOC", start, prediction)
      op = %{type: :custom, module: PrivateField, options: %{pid: self()}}
      ops = [operators: %{location: op}]
      assert {:ok, spans} = Obscura.analyze(text, opts)
      assert {:ok, direct} = Obscura.redact(text, ops ++ opts)
      assert {:ok, staged} = Obscura.anonymize(text, spans, ops)

      for result <- [direct, staged] do
        assert_received {:private_field, :location, ^city}
        refute String.ends_with?(result.text, String.slice(tail, -4..-1))
      end

      refute_received {:private_field, _, _}
    end
  end

  test "a mixed location loses reader access before it can displace the country" do
    prefix = "Address: 42 Oak Street | Country: "
    custom = %{type: :custom, module: PrivateField, options: %{pid: self()}}

    for profile <- [:balanced, :accurate],
        separator <- [", ", " / ", " • ", " — ", "\t"],
        policy <- [
          [],
          [conflict_strategy: :prefer_longer],
          [conflict_strategy: :prefer_higher_confidence]
        ] do
      tail = "Canada" <> separator <> "Passport #K74200000"
      text = prefix <> tail
      opts = policy ++ model_options(profile, "LOC", prefix, tail)
      assert {:ok, spans} = Obscura.analyze(text, opts)

      for op <- [custom, %{type: :hash}, %{type: :mask, keep_last: 4}] do
        operators = [operators: %{street_address: %{type: :replace}, location: op}]
        assert {:ok, direct} = Obscura.redact(text, operators ++ opts)
        assert {:ok, staged} = Obscura.anonymize(text, spans, operators)

        for result <- [direct, staged] do
          # Hash output can coincidentally contain any four digits.
          assert Enum.any?(result.items, fn item ->
                   item.operator == :replace and item.source_byte_end == byte_size(text) and
                     item.source_byte_start <= byte_size(text) - byte_size("K74200000")
                 end)

          assert [%{source_byte_start: first, source_byte_end: last} = item] =
                   Enum.filter(result.items, &(&1.operator == op.type))

          assert binary_part(text, first, last - first) == "Canada"
          if op.type == :hash, do: assert(Hash.verify("Canada", item.replacement))
          if op.type == :custom, do: assert_received({:private_field, :location, "Canada"})
        end

        refute_received {:private_field, _, _}
      end
    end
  end

  test "location models cannot reclaim the protected suffix of a precise field" do
    for {prefix, city, suffix} <- [
          {"Address: 42 Oak Street | Country: ", "Canada", " PIN 81924"},
          {"Address: 42 Oak Street, ", "London", " SW1A 1AA"}
        ],
        profile <- [:balanced, :accurate],
        first <- [prefix, prefix <> city <> " "] do
      text = prefix <> city <> suffix
      predicted = binary_part(text, byte_size(first), byte_size(text) - byte_size(first))
      opts = [entities: [:location]] ++ model_options(profile, "LOC", first, predicted)
      custom = %{type: :custom, module: PrivateField, options: %{pid: self()}}
      ops = [operators: %{location: custom}]
      assert {:ok, spans} = Obscura.analyze(text, opts)
      assert {:ok, result} = Obscura.anonymize(text, spans, ops)
      assert result.text == prefix <> "[PRIVATE][REDACTED]"
      assert_received {:private_field, :location, ^city}
      refute_received {:private_field, _, _}
    end
  end

  test "narrowing a mixed model prediction never overrides explicit deletion" do
    prefix = "Address: 846 Birch Road | Country: "
    tail = "France；Jane Smith"
    opts = model_options(:balanced, "PERSON", prefix, tail)
    custom = %{type: :custom, module: PrivateField, options: %{pid: self()}}
    ops = %{person: %{type: :redact}, location: custom}

    assert {:ok, out} = Obscura.redact(prefix <> tail, [operators: ops] ++ opts)
    refute_received {:private_field, _, _}

    assert Enum.any?(
             out.items,
             &(&1.operator == :redact and &1.source_byte_start == byte_size(prefix) and
                 &1.source_byte_end == byte_size(prefix <> tail))
           )
  end

  test "a separately labeled location stays out of the street address vault" do
    for {separator, label, city} <- [
          {" | ", "Birthplace", "Toronto"},
          {" | ", "Where", "Denver"},
          {"; ", "Destination", "London"},
          {", ", "Country", "France"}
        ],
        default <- [:replace, :mask, :hash],
        profile <- [:balanced, :accurate, :fast] do
      assert {:ok, vault} = Memory.start_link()
      prefix = "123 Oak Street" <> separator <> label <> ": "
      text = "Address: " <> prefix <> city

      operators = %{default: %{type: default}, street_address: %{type: :pseudonymize}}
      opts = [operators: operators, vault: vault, include_text: false] ++ options(profile)

      assert {:ok, result} = Obscura.redact(text, opts)
      assert [address, %{entity: :location, operator: ^default}] = result.items
      assert {:ok, %{value: ^prefix}} = Vault.lookup_token(vault, address.replacement)
      assert {:ok, restored} = Obscura.rehydrate(result.text, vault: vault)
      refute restored =~ city
    end
  end

  test "a model location after a field label is independent of the preceding address city" do
    assert {:ok, vault} = Memory.start_link()
    prefix = "123 Oak Street, Denver | Hometown: "
    text = "Address: " <> prefix <> "Toronto"

    serving =
      FakeServing.new([
        %{label: "LOC", start: 25, end: 31, score: 0.99},
        %{label: "LOC", start: byte_size(text) - 7, end: byte_size(text), score: 0.99}
      ])

    opts = [
      profile: :balanced,
      serving: serving,
      vault: vault,
      include_text: false,
      operators: %{street_address: %{type: :pseudonymize}}
    ]

    assert {:ok, result} = Obscura.redact(text, opts)
    assert [address, %{entity: :location, replacement: "[REDACTED]"}] = result.items
    assert {:ok, %{value: ^prefix}} = Vault.lookup_token(vault, address.replacement)

    assert {:ok, "Address: 123 Oak Street, Denver | Hometown: [REDACTED]"} =
             Obscura.rehydrate(result.text, vault: vault)
  end

  test "an enclosing mask cannot reveal a pseudonymized identifier's suffix" do
    for profile <- [:balanced, :accurate],
        {entity, label, secret} <- [
          {:us_ssn, "SSN", "123-45-6789"},
          {:phone, "Phone", "202-555-0188"}
        ],
        {outer, inner} <- address_routes(entity) do
      assert {:ok, vault} = Memory.start_link()
      prefix = "123 Oak Street | #{label}: "

      operators = %{
        outer => %{type: :mask, keep_last: 4},
        inner => %{type: :pseudonymize}
      }

      opts = [operators: operators, vault: vault] ++ options(profile)
      assert {:ok, result} = Obscura.redact("Address: " <> prefix <> secret, opts)
      refute result.text =~ String.slice(secret, -4, 4)
      assert [%{operator: :mask}, %{operator: :pseudonymize, replacement: token}] = result.items
      assert result.text == "Address: " <> String.duplicate("*", String.length(prefix)) <> token
      assert {:ok, %{value: ^secret}} = Vault.lookup_token(vault, token)
    end
  end

  test "a fallback mask or hash cannot collapse address tokens that differ only by city" do
    for default <- [:mask, :hash, :replace] do
      assert {:ok, vault} = Memory.start_link()
      operators = %{default: %{type: default}, street_address: %{type: :pseudonymize}}
      opts = [profile: :fast, vault: vault, operators: operators]

      tokens =
        for city <- ["Denver", "London"] do
          address = "123 Oak Street, " <> city
          text = "Address: " <> address
          assert {:ok, result} = Obscura.redact(text, opts)
          assert {:ok, ^text} = Obscura.rehydrate(result.text, vault: vault)
          assert [%{entity: :street_address, replacement: token}] = result.items
          assert {:ok, %{value: ^address}} = Vault.lookup_token(vault, token)
          token
        end

      assert [first, second] = tokens
      refute first == second
    end
  end

  test "an address mask cannot reveal the last digits of a deleted SSN" do
    text = "Address: 123 Oak Street | SSN: 123-45-6789"
    operators = %{default: %{type: :mask, keep_last: 4}, us_ssn: %{type: :redact}}

    for profile <- [:balanced, :accurate],
        policy <- [[], [conflict_strategy: :prefer_longer], [conflict_strategy: :aggressive]] do
      opts = [operators: operators] ++ policy ++ options(profile)
      assert {:ok, result} = Obscura.redact(text, opts)
      refute result.text =~ "6789"
      assert Enum.any?(result.items, &(&1.entity == :us_ssn and &1.operator == :redact))
    end
  end

  test "anonymizing retained model results masks the whole name containing a domain" do
    for {text, first, last, expected} <- [
          {"John Paul Smith.Jr", 0, 18, "******************"},
          {"I spoke to Alice B.Smith at noon.", 11, 24, "I spoke to ************* at noon."}
        ] do
      serving = FakeServing.new([%{label: "PERSON", start: first, end: last, score: 0.99}])
      opts = [profile: :balanced, serving: serving, conflict_strategy: :none]
      assert {:ok, [%{entity: :person}, %{entity: :domain}] = spans} = Obscura.analyze(text, opts)

      for detections <- [spans, Enum.reverse(spans)] do
        assert {:ok, %{text: ^expected, items: [item]}} =
                 Obscura.anonymize(text, detections, operators: %{default: %{type: :mask}})

        assert {item.entity, item.source_byte_start, item.source_byte_end} ==
                 {:person, first, last}
      end
    end
  end

  test "an address containing a city can be redacted with overlap-preserving policies" do
    text = "Address: 123 Oak Street, Denver"

    for profile <- [:balanced, :accurate], strategy <- [:none, false, :presidio_like] do
      opts = [conflict_strategy: strategy] ++ options(profile)
      assert {:ok, %{text: "Address: [REDACTED]", items: [item]}} = Obscura.redact(text, opts)
      assert {item.source_byte_start, item.source_byte_end} == {9, byte_size(text)}
      assert {:ok, %{data: %{note: "Address: [REDACTED]"}}} = Obscura.redact(%{note: text}, opts)
    end
  end

  test "redaction keeps the model's tail when a structured identifier overlaps it" do
    text = "Alice alice@example.com here"
    serving = FakeServing.new([%{label: "PERSON", start: 0, end: 11, score: 0.99}])
    opts = [profile: :balanced, serving: serving, entities: [:person, :email]]
    assert {:ok, [%{entity: :email}]} = Obscura.analyze(text, opts)
    assert {:ok, %{text: "[REDACTED] here", items: [item]}} = Obscura.redact(text, opts)
    assert {item.source_byte_start, item.source_byte_end} == {0, 23}
    assert {:ok, %{data: %{note: "[REDACTED] here"}}} = Obscura.redact(%{note: text}, opts)

    for {operators, expected} <- [
          {%{phone: %{type: :mask}}, "[REDACTED] here"},
          {%{conflict_policy: :none}, "[REDACTED] here"},
          {%{default: %{type: :redact}}, " here"}
        ] do
      mixed_opts = [operators: operators] ++ opts
      assert {:ok, %{text: ^expected}} = Obscura.redact(text, mixed_opts)
      assert {:ok, %{data: %{note: ^expected}}} = Obscura.redact(%{note: text}, mixed_opts)
    end
  end
end
