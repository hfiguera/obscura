defmodule Obscura.Eval.OperatorPrivacy do
  @moduledoc """
  Synthetic checks of operator outputs, callback inputs and both vaults.
  Reports contain counts and scenario identifiers only.
  """

  alias Obscura.Operator.Hash
  alias Obscura.Vault
  alias Obscura.Vault.Memory

  defmodule Probe do
    @moduledoc false
    @behaviour Obscura.Operator.Custom
    @impl true
    def apply(value, context, options) do
      send(options.pid, {options.ref, context.entity, value})
      {:ok, "[PRIVATE]"}
    end
  end

  @fields [
    {:us_ssn, "SSN", "123-45-6789"},
    {:phone, "Phone", "202-555-0188"},
    {:credit_card, "Card", "4111 1111 1111 1111"},
    {:email, "Email", "alice@example.com"},
    {:location, "Where", "Denver"}
  ]
  @policies [:implicit, :prefer_longer, :prefer_higher_confidence]
  @operators [:replace, :redact, :mask, :hash, :custom, :pseudonymize, :inherited, :fallback]
  @units [street: "", apartment: ", Apt #4", suite: ", Suite #405", wrapped_suite: ",\nSuite B"]
  @breaks [inline: " ", lf: "\n", crlf: "\r\n  "]
  @punctuated_units [
    floor: "Fl. 2",
    building: "Bldg. B",
    unit: "Unit: 1",
    apartment: "Apt: 4",
    box: "P.O. Box 4",
    numbered: "Unit No. 6"
  ]
  @wrapped_breaks [lf: "\n", crlf: "\r\n", blank: "\n\n", blank_crlf: "\r\n\r\n"]
  @wrapped_tails [
    plain: "Denver",
    city: "City: Denver",
    equals: "City=Denver",
    parentheses: "Denver (ZIP: 80202)",
    dash: "Denver - ZIP: 80202",
    semicolon: "Denver; CO 80202",
    pipe: "Denver | CO 80202",
    country: "Lima; Peru"
  ]
  @continuations [
    {:province, nil, "City: Toronto Province: Ontario Postal Code: M5V 2T6",
     ["Toronto", "Ontario", "M5V 2T6"]},
    {:state, nil, "City: Denver State: CO ZIP: 80202", ["Denver", "CO", "80202"]},
    {:postal, nil, "London | Postal Code: SW1A 1AA", ["London", "SW1A 1AA"]},
    {:zip, nil, "Seattle WA | 98101", ["Seattle WA", "98101"]},
    {:passport, nil, "Denver | Passport: A12345678", ["Denver", "A12345678"]},
    {:where, nil, "Denver | Where: New York", ["Denver", "New York"]},
    {:contact, "Denver", " | Contact: Jane Smith", ["Jane Smith"]},
    {:unlabelled, "Denver", " | Jane Smith", ["Jane Smith"]},
    {:semicolon, "Seattle", "; Mary Jones", ["Mary Jones"]},
    {:phone, "Denver", " | Jane Smith | Phone: 202-555-0188", ["Jane Smith", "202-555-0188"]}
  ]
  @localities [
    short: "Lima",
    multiword: "New York",
    state: "Denver, Colorado",
    zip: "Denver, CO 80202",
    other_zip: "Denver, CO 80203",
    unpunctuated: "Seattle WA 98101"
  ]
  @routes [
    replace: :default,
    mask: :mask,
    mask: :custom,
    pseudonymize: :fallback,
    pseudonymize: :inherited
  ]

  def run(runtime) do
    fields =
      Enum.map(@fields, fn {entity, label, value} ->
        {entity, "123 Oak Street | " <> label <> ": ", value}
      end)

    measure(runtime, fields)
  end

  # Replay known boundaries without requiring a particular model to
  # recognize a wrapped name or a location in prose.
  def supplied do
    measure(:supplied, [
      {:person, "123 Oak Street | Contact: ", "Jane\nDoe"},
      {:location, "123 Oak Street. I grew up in ", "Lima"}
    ])
  end

  defp measure(runtime, fields) do
    {:ok, outer} = Memory.start_link()
    {:ok, inner} = Memory.start_link()

    try do
      identifiers = identifier_cases(runtime, fields, outer, inner)

      additional =
        if runtime == :supplied do
          policy_cases()
        else
          postal_cases(runtime, outer, inner) ++ boundary_cases(runtime, outer, inner)
        end

      summarize(identifiers ++ additional)
    after
      GenServer.stop(outer)
      GenServer.stop(inner)
    end
  end

  defp policy_cases do
    spans =
      for {entity, first, last} <- [
            {:person, 0, 14},
            {:title, 0, 3},
            {:organization, 9, 21},
            {:location, 15, 21}
          ],
          do: %{entity: entity, byte_start: first, byte_end: last}

    for policy <- [:prefer_longer, :prefer_higher_confidence, :aggressive],
        operator <- [:mask, :replace],
        {order, input} <- [forward: spans, reverse: Enum.reverse(spans)] do
      ops = %{title: %{type: :redact}, default: %{type: operator}}
      opts = [operators: ops, conflict_strategy: policy, telemetry: false]
      result = Obscura.anonymize("Dr. Jane Smith London!", input, opts)

      %{
        suite: :policy_cuts,
        policy: policy,
        operator: operator,
        order: order,
        failures: policy_failures(result)
      }
    end
  end

  defp policy_failures({:ok, %{text: text, items: items}}) do
    checks = [
      output: Regex.match?(~r/\A(?:\*|\[REDACTED\]|\s)+!\z/u, text),
      deletion:
        match?([%{operator: :redact, source_byte_start: 0, source_byte_end: 3} | _], items),
      coverage: Enum.all?([3..13, 15..20], &covered?(&1, items))
    ]

    for {check, false} <- checks, do: check
  end

  defp policy_failures(_), do: [:output]

  defp covered?(range, items) do
    Enum.all?(range, fn byte ->
      Enum.any?(items, &(&1.source_byte_start <= byte and byte < &1.source_byte_end))
    end)
  end

  defp identifier_cases(runtime, fields, outer, inner) do
    for {entity, prefix, value} <- fields,
        address <- [:mask, :pseudonymize],
        operator <- @operators,
        policy <- @policies do
      scenario = %{
        entity: entity,
        prefix: prefix,
        value: value,
        address: address,
        operator: operator,
        policy: policy
      }

      failures = check(runtime, scenario, outer, inner)

      %{
        suite: :identifiers,
        entity: entity,
        address: address,
        operator: operator,
        policy: policy,
        failures: failures
      }
    end
  end

  # Build the expected whole address independently of the recognizers.
  # Only format identifiers and failed check names leave the benchmark.
  defp postal_cases(runtime, outer, inner) do
    for {unit_id, unit} <- @units,
        {break_id, gap} <- @breaks,
        {locality_id, locality} <- @localities,
        {address, operator} <- @routes do
      value = "123 Oak Street" <> unit <> "," <> gap <> locality

      scenario = %{
        suite: :postal,
        unit: unit_id,
        separator: break_id,
        locality: locality_id,
        address: address,
        operator: operator
      }

      Map.put(scenario, :failures, check_postal(runtime, scenario, value, outer, inner))
    end
  end

  defp boundary_cases(runtime, outer, inner) do
    units =
      for {unit_id, unit} <- @punctuated_units, operator <- [:mask, :custom, :inherited] do
        value = "123 Oak Street, " <> unit <> ", Lima"
        scenario = %{suite: :punctuation, unit: unit_id, address: :mask, operator: operator}
        Map.put(scenario, :failures, check_postal(runtime, scenario, value, outer, inner))
      end

    wrapped =
      for {separator, gap} <- @wrapped_breaks, {format, tail} <- @wrapped_tails do
        value = "123 Oak Street," <> gap <> tail

        scenario = %{
          suite: :wrapped,
          separator: separator,
          format: format,
          address: :replace,
          operator: :default
        }

        Map.put(scenario, :failures, check_postal(runtime, scenario, value, outer, inner))
      end

    units ++ wrapped ++ continuation_cases(runtime, outer) ++ layout_cases(runtime, outer)
  end

  # These are literal source values, independent of the postal parser.
  # Check all bytes, including gaps in an address and the locality after
  # an intervening field. Only a named location may be read or restored.
  defp layouts do
    numbers =
      for {key, gap} <- [number: "\n", indented: "\r\n  "] do
        value = "123" <> gap <> "Oak Street\nSuite 32\nDenver, CO 80203"
        {key, "Address: " <> value, [value], nil}
      end

    units =
      for {key, unit} <- [
            suite: "Suite (4B)",
            apt: "Apt4B",
            ste: "Ste320",
            compact: "Suite320",
            unknown: "Apt/Unit 4B"
          ] do
        text = "Address: 123 Oak Street\n" <> unit <> " | Passport: A12345678\nDenver, CO 80203"
        {key, text, ["123 Oak Street", unit, "A12345678", "Denver, CO 80203"], nil}
      end

    inline = [
      {:prose, "Mail to this address: 123 Main Street; Apt 4B, Denver",
       ["123 Main Street; Apt 4B, Denver"], nil},
      {:international, "Address: 12 Rue Victor Hugo; Apt 3, Paris",
       ["12 Rue Victor Hugo; Apt 3, Paris"], nil},
      {:passport, "Address: 14 Elm Terrace, Boston | Passport: A12345678",
       ["14 Elm Terrace, Boston", "A12345678"], nil},
      {:contact, "Address: 14 Elm Terrace, Boston; Jane Smith",
       ["14 Elm Terrace, Boston", "Jane Smith"], nil},
      {:wide_pipe, "Address: 123 Oak Street | Country: France｜Passport：A12345678",
       ["123 Oak Street", "A12345678"], "France"},
      {:wide_semicolon, "Address: 123 Oak Street | Destination: London；Jane Smith",
       ["123 Oak Street", "Jane Smith"], "London"}
    ]

    numbers ++ units ++ inline
  end

  defp layout_cases(runtime, vault) do
    for {format, text, values, location} <- layouts(),
        operator <-
          if(location,
            do: [:default, :mask, :custom, :pseudonymize],
            else: [:default, :mask, :redact]
          ) do
      :ok = Vault.clear(vault)
      ref = make_ref()
      entity = if location, do: :location, else: :street_address
      keep = if location, do: 2, else: 0

      ops =
        if operator == :default, do: %{}, else: %{entity => config(operator, vault, keep, ref)}

      result = Obscura.redact(text, profile: runtime, operators: ops, telemetry: false)
      calls = if operator == :custom, do: [{:location, location}], else: []

      checks = [
        callback: collect(ref) == calls,
        location_vault: vault_exact?(vault, operator == :pseudonymize, :location, location),
        output: layout_output?(result, text, values, location, operator, vault)
      ]

      %{
        suite: :layouts,
        format: format,
        operator: operator,
        failures: for({check, false} <- checks, do: check)
      }
    end
  end

  defp layout_output?({:ok, %{text: text, items: items}}, input, values, location, op, vault) do
    safe =
      Enum.filter(items, fn item ->
        item.operator in [:replace, :redact] or
          (item.operator == :mask and Regex.match?(~r/\A\*+\z/, item.replacement))
      end)

    case Obscura.rehydrate(text, vault: vault) do
      {:ok, restored} ->
        Enum.all?(values, fn value ->
          {pos, size} = :binary.match(input, value)
          covered?(pos..(pos + size - 1), safe) and not String.contains?(restored, value)
        end) and location_output?(items, input, location, op, vault)

      _ ->
        false
    end
  end

  defp layout_output?(_, _, _, _, _, _), do: false
  defp location_output?(_, _, nil, _, _), do: true

  defp location_output?(items, input, value, op, vault) do
    {pos, size} = :binary.match(input, value)

    if op == :default do
      covered?(pos..(pos + size - 1), Enum.filter(items, &(&1.operator == :replace)))
    else
      Enum.any?(items, fn item ->
        item.entity == :location and item.source_byte_start == pos and
          item.source_byte_end == pos + size and valid?(item, op, value, vault)
      end)
    end
  end

  defp continuation_cases(runtime, outer) do
    for {separator, gap} <- @wrapped_breaks,
        {format, city, tail, protected} <- @continuations,
        operator <- if(city, do: [:default, :mask, :custom, :pseudonymize], else: [:default]) do
      prefix = "123 Oak Street," <> gap <> (city || "")
      address = String.trim_trailing(prefix)
      input = "Address: " <> prefix <> tail
      :ok = Vault.clear(outer)
      ref = make_ref()

      ops =
        if operator == :default, do: %{}, else: %{street_address: config(operator, outer, 4, ref)}

      opts = [profile: runtime, operators: ops, include_text: false, telemetry: false]
      result = Obscura.redact(input, opts)
      expected = if operator == :custom, do: [{:street_address, address}], else: []

      checks = [
        callback: collect(ref) == expected,
        address_vault: vault_exact?(outer, operator == :pseudonymize, :street_address, address),
        output: continuation_output?(result, input, address, operator, protected, outer)
      ]

      %{
        suite: :continuations,
        separator: separator,
        format: format,
        operator: operator,
        failures: for({check, false} <- checks, do: check)
      }
    end
  end

  defp continuation_output?(
         {:ok, %{items: [first | _] = items, text: text}},
         input,
         address,
         op,
         values,
         vault
       ) do
    replacements = Enum.filter(items, &(&1.operator == :replace))

    protected = if op == :default, do: [address | values], else: values

    Enum.all?(protected, fn value ->
      {pos, size} = :binary.match(input, value)
      covered?(pos..(pos + size - 1), replacements) and not String.contains?(text, value)
    end) and continuation_address?(first, op, address, vault)
  end

  defp continuation_output?(_, _, _, _, _, _), do: false

  defp continuation_address?(_, :default, _, _), do: true

  defp continuation_address?(item, :mask, address, _) do
    item.operator == :mask and
      item.replacement ==
        String.duplicate("*", String.length(address) - 4) <> String.slice(address, -4, 4)
  end

  defp continuation_address?(item, :custom, address, vault),
    do: valid?(item, :custom, address, vault)

  defp continuation_address?(item, :pseudonymize, address, vault) do
    valid?(item, :pseudonymize, address, vault) and
      Obscura.rehydrate(item.replacement, vault: vault) == {:ok, address}
  end

  defp check_postal(runtime, scenario, value, outer, inner) do
    :ok = Vault.clear(outer)
    :ok = Vault.clear(inner)
    ref = make_ref()
    ops = postal_operators(scenario, outer, inner, ref)
    input = "Address: " <> value
    opts = [profile: runtime, operators: ops, include_text: false, telemetry: false]
    result = Obscura.redact(input, opts)
    token? = scenario.address == :pseudonymize

    checks = [
      callback: collect(ref) == [],
      address_vault: vault_exact?(outer, token?, :street_address, value),
      fallback_vault: empty_vault?(inner),
      output: postal_output?(result, scenario.address, value, outer),
      rehydration: postal_restored?(result, input, token?, outer, inner)
    ]

    for {check, false} <- checks, do: check
  end

  defp postal_operators(%{operator: :default}, _, _, _), do: %{}

  defp postal_operators(scenario, outer, inner, ref) do
    base = %{street_address: config(scenario.address, outer, 1, ref)}

    case scenario.operator do
      :fallback -> base
      :inherited -> Map.put(base, :default, config(:pseudonymize, inner, 4, ref))
      op -> Map.put(base, :default, config(op, inner, 4, ref))
    end
  end

  # Default replacement can cover an address with one or several labels.
  # The only permitted gaps between placeholders are whitespace.
  defp postal_output?({:ok, %{items: items, text: text}}, :replace, _, _) do
    Regex.match?(~r/\AAddress: (?:\[REDACTED\]\s*)+\z/u, text) and
      Enum.all?(items, &(&1.operator == :replace))
  end

  defp postal_output?(
         {:ok, %{items: [%{entity: :street_address} = item], text: text}},
         op,
         value,
         vault
       ) do
    text == "Address: " <> item.replacement and item.operator == op and
      case op do
        :mask ->
          item.replacement ==
            String.duplicate("*", String.length(value) - 1) <> String.last(value)

        :pseudonymize ->
          valid?(item, op, value, vault)
      end
  end

  defp postal_output?(_, _, _, _), do: false

  defp postal_restored?({:ok, %{text: text}}, input, token?, outer, inner) do
    expected = if token?, do: input, else: text

    Obscura.rehydrate(text, vault: outer) == {:ok, expected} and
      Obscura.rehydrate(text, vault: inner) == {:ok, text}
  end

  defp postal_restored?(_, _, _, _, _), do: false

  defp check(runtime, scenario, outer, inner) do
    :ok = Vault.clear(outer)
    :ok = Vault.clear(inner)
    ref = make_ref()
    operators = operators(scenario, outer, inner, ref)
    opts = [operators: operators, telemetry: false]

    opts =
      if scenario.policy == :implicit,
        do: opts,
        else: Keyword.put(opts, :conflict_strategy, scenario.policy)

    result = apply_case(runtime, scenario, opts)
    calls = collect(ref)
    expected = if scenario.operator == :custom, do: [{scenario.entity, scenario.value}], else: []

    checks = [
      callback: calls == expected,
      address_vault:
        vault_exact?(outer, scenario.address == :pseudonymize, :street_address, scenario.prefix),
      identifier_vault:
        vault_exact?(
          inner,
          scenario.operator in [:pseudonymize, :inherited],
          scenario.entity,
          scenario.value
        )
    ]

    for {check, false} <- checks ++ output_checks(result, scenario, outer, inner), do: check
  end

  defp apply_case(:supplied, s, opts) do
    prefix = "Address: " <> s.prefix
    text = prefix <> s.value
    [line | _] = String.split(text, "\n")

    spans = [
      %{entity: :street_address, byte_start: byte_size("Address: "), byte_end: byte_size(line)},
      %{entity: s.entity, byte_start: byte_size(prefix), byte_end: byte_size(text)}
    ]

    Obscura.anonymize(text, spans, opts)
  end

  defp apply_case(runtime, s, opts) do
    Obscura.redact(
      "Address: " <> s.prefix <> s.value,
      [profile: runtime, include_text: false] ++ opts
    )
  end

  defp operators(s, outer, inner, ref) do
    base = %{street_address: config(s.address, outer, 4, ref)}

    case s.operator do
      :fallback -> base
      :inherited -> Map.put(base, :default, config(:pseudonymize, inner, 2, ref))
      op -> Map.put(base, s.entity, config(op, inner, 2, ref))
    end
  end

  defp config(:mask, _, keep, _), do: %{type: :mask, keep_last: keep}

  defp config(:custom, _, _, ref),
    do: %{type: :custom, module: Probe, options: %{pid: self(), ref: ref}}

  defp config(:pseudonymize, vault, _, _), do: %{type: :pseudonymize, vault: vault}
  defp config(:replace, _, _, _), do: %{type: :replace, value: "[HIDDEN]"}
  defp config(type, _, _, _), do: %{type: type}

  defp collect(ref) do
    receive do
      {^ref, entity, value} -> [{entity, value} | collect(ref)]
    after
      0 -> []
    end
  end

  defp empty_vault?(vault), do: match?({:ok, %{size: 0}}, Vault.info(vault))

  defp vault_exact?(vault, false, _, _), do: empty_vault?(vault)

  defp vault_exact?(vault, true, entity, value) do
    match?({:ok, %{size: 1}}, Vault.info(vault)) and
      match?({:ok, _}, Vault.lookup_value(vault, entity, value))
  end

  defp output_checks({:ok, %{items: [address, field], text: text}}, s, outer, inner) do
    prefix = "Address: " <> address.replacement
    expected = if s.address == :pseudonymize, do: "Address: " <> s.prefix, else: prefix
    restored = if s.operator in [:pseudonymize, :inherited], do: s.value, else: field.replacement

    [
      output:
        text == prefix <> field.replacement and field.entity == s.entity and
          valid?(address, s.address, s.prefix, outer) and
          valid?(field, s.operator, s.value, inner),
      rehydration:
        Obscura.rehydrate(text, vault: outer) == {:ok, expected <> field.replacement} and
          Obscura.rehydrate(text, vault: inner) == {:ok, prefix <> restored}
    ]
  end

  defp output_checks(_, _, _, _), do: [output: false, rehydration: false]

  defp valid?(item, :fallback, _, _),
    do: item.operator == :replace and item.replacement == "[REDACTED]"

  defp valid?(item, :inherited, value, vault), do: valid?(item, :pseudonymize, value, vault)
  defp valid?(%{operator: op}, expected, _, _) when op != expected, do: false

  defp valid?(item, :mask, value, _) do
    keep = if item.entity == :street_address, do: 0, else: 2

    item.replacement ==
      String.duplicate("*", String.length(value) - keep) <> String.slice(value, -keep, keep)
  end

  defp valid?(item, :pseudonymize, value, vault) do
    match?({:ok, %{value: ^value}}, Vault.lookup_token(vault, item.replacement))
  end

  defp valid?(item, :hash, value, _), do: Hash.verify(value, item.replacement)
  defp valid?(item, :replace, _, _), do: item.replacement == "[HIDDEN]"
  defp valid?(item, :redact, _, _), do: item.replacement == ""
  defp valid?(item, :custom, _, _), do: item.replacement == "[PRIVATE]"

  defp summarize(rows) do
    failures = Enum.reject(rows, &(&1.failures == []))

    %{
      total: length(rows),
      passed: length(rows) - length(failures),
      per_operator: counts_by(rows, :operator),
      per_suite: counts_by(rows, :suite),
      failed_checks: Enum.frequencies(Enum.flat_map(failures, & &1.failures)),
      failures: failures
    }
  end

  defp counts_by(rows, key) do
    Map.new(Enum.group_by(rows, &Map.fetch!(&1, key)), fn {group, cases} ->
      {group, %{total: length(cases), passed: Enum.count(cases, &(&1.failures == []))}}
    end)
  end
end
