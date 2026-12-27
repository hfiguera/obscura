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
          entity: entity,
          address: address,
          operator: operator,
          policy: policy,
          failures: failures
        }
      end
      |> summarize()
    after
      GenServer.stop(outer)
      GenServer.stop(inner)
    end
  end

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

  defp vault_exact?(vault, false, _, _), do: match?({:ok, %{size: 0}}, Vault.info(vault))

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

    per_operator =
      Map.new(Enum.group_by(rows, & &1.operator), fn {op, cases} ->
        {op, %{total: length(cases), passed: Enum.count(cases, &(&1.failures == []))}}
      end)

    %{
      total: length(rows),
      passed: length(rows) - length(failures),
      per_operator: per_operator,
      failed_checks: Enum.frequencies(Enum.flat_map(failures, & &1.failures)),
      failures: failures
    }
  end
end
