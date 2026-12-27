defmodule Obscura.Eval.PrivacyHoldout do
  @moduledoc false
  alias Obscura.Vault
  alias Obscura.Vault.Memory

  defmodule Probe do
    @behaviour Obscura.Operator.Custom
    @impl true
    def apply(value, context, opts) do
      send(opts.pid, {opts.ref, context.entity, value})
      {:ok, "[PRIVATE]"}
    end
  end

  def run(runtime, records) do
    {:ok, vault} = Memory.start_link()

    try do
      Enum.map(records, &check(runtime, &1, vault))
    after
      GenServer.stop(vault)
    end
  end

  defp check(runtime, row, vault) do
    :ok = Vault.clear(vault)
    ref = make_ref()

    reader = Map.get(row, :reader, :street_address)

    config =
      case row.operator do
        :replace ->
          %{}

        :custom ->
          %{reader => %{type: :custom, module: Probe, options: %{pid: self(), ref: ref}}}

        :mask ->
          %{reader => %{type: :mask, keep_last: 4}}

        :pseudonymize ->
          %{reader => %{type: :pseudonymize, vault: vault}}
      end

    config =
      if reader == :location,
        do: Map.put(config, :street_address, %{type: :replace}),
        else: config

    opts = [
      profile: runtime,
      language: row.language,
      include_text: false,
      telemetry: false,
      operators: config
    ]

    opts =
      if row.policy == :implicit,
        do: opts,
        else: Keyword.put(opts, :conflict_strategy, row.policy)

    input = if row.layout == :card, do: %{note: row.text}, else: row.text
    result = Obscura.redact(input, opts)
    reads = collect(ref)

    failures =
      case result do
        {:ok, %{items: items} = out} ->
          text = if row.layout == :card, do: out.data.note, else: out.text
          failures(row, items, text, reads, vault)

        _ ->
          [:redaction]
      end

    Map.take(row, [:id, :entity, :layout, :language, :operator, :policy])
    |> Map.put(:failures, failures)
  end

  defp collect(ref) do
    receive do
      {^ref, entity, value} -> [{entity, value} | collect(ref)]
    after
      0 -> []
    end
  end

  defp failures(row, items, text, reads, vault) do
    # An explicit independent detection may replace part of the name.
    # Check every byte, even when a partial leak breaks a substring search.
    protected = Enum.filter(items, &(&1.operator == :replace))
    tokens = Enum.filter(items, &(&1.operator == :pseudonymize))

    checks = [
      address: covered?(items, row.address_start, row.address_end),
      locality: locality_covered?(items, row),
      independent:
        covered?(protected, row.first, row.last) and not String.contains?(text, row.secret),
      boundary: Enum.all?(items, &safe_route?(&1, row)) and routed?(items, row),
      callback: callbacks?(row, reads, items),
      vault: vault?(row, vault, tokens, text),
      control: String.ends_with?(text, "\n-- end --")
    ]

    for {check, false} <- checks, do: check
  end

  defp locality_covered?(items, %{locality: value, text: text}) when is_binary(value) do
    {start, size} = :binary.match(text, value)
    covered?(items, start, start + size)
  end

  defp locality_covered?(_, _), do: true

  defp routed?(items, %{reader: :location, operator: op} = row) when op != :replace do
    Enum.any?(items, &(&1.operator == op and source(&1, row) == "France"))
  end

  defp routed?(_, _), do: true

  defp covered?(items, first, last) do
    Enum.all?(first..(last - 1), fn i ->
      Enum.any?(items, &(&1.source_byte_start <= i and i < &1.source_byte_end))
    end)
  end

  defp safe_route?(%{operator: :replace}, _), do: true

  defp safe_route?(item, %{reader: :location} = row) do
    item.entity == :location and item.operator == row.operator and source(item, row) == "France" and
      (item.operator != :mask or safe_mask?(item, row))
  end

  defp safe_route?(item, row) do
    item.operator == row.operator and item.entity == :street_address and
      item.source_byte_start >= row.address_start and item.source_byte_end <= row.first and
      (item.operator != :mask or safe_mask?(item, row))
  end

  defp safe_mask?(item, row) do
    value = source(item, row)
    size = String.length(value)
    kept = min(size, 4)

    item.replacement in [
      String.duplicate("*", size),
      String.duplicate("*", size - kept) <> String.slice(value, -kept, kept)
    ]
  end

  defp callbacks?(row, reads, items) do
    expected = for item <- items, item.operator == :custom, do: {item.entity, source(item, row)}

    reads == expected and
      Enum.all?(reads, fn {_, value} -> not String.contains?(value, row.secret) end)
  end

  defp vault?(row, vault, tokens, text) do
    {:ok, %{size: count}} = Vault.info(vault)

    count == length(Enum.uniq_by(tokens, & &1.replacement)) and
      Enum.all?(tokens, fn item ->
        expected = source(item, row)
        match?({:ok, %{value: ^expected}}, Vault.lookup_token(vault, item.replacement))
      end) and restored?(text, vault, row.secret)
  end

  defp restored?(text, vault, secret) do
    case Obscura.rehydrate(text, vault: vault) do
      {:ok, restored} -> not String.contains?(restored, secret)
      _ -> false
    end
  end

  defp source(item, row),
    do:
      binary_part(row.text, item.source_byte_start, item.source_byte_end - item.source_byte_start)
end
