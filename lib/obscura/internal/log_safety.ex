defmodule Obscura.Internal.LogSafety do
  @moduledoc false

  alias Obscura.Internal.CredentialFields

  @filtered "[FILTERED]"
  @filtered_key_prefix "[FILTERED KEY "

  @max_parameter_keys 64
  @max_parameter_key_bytes 4_096
  @max_parameter_nodes 1_024
  @max_parameter_value_bytes 65_536
  @max_parameter_analysis_terms 128
  @max_realtime_parameter_analysis_bytes 4_096
  @max_numeric_digits 64
  @max_numeric_magnitude Integer.pow(10, @max_numeric_digits)

  @type mode :: :logger | :request | :realtime
  @type key_entities :: [atom()] | :filter_all

  @spec redaction_enabled?(keyword()) :: boolean()
  def redaction_enabled?(opts), do: Enum.all?(Keyword.get_values(opts, :dry_run), &(&1 == false))

  # Resolve credential fields before a value reaches a recognizer or callback.
  @spec redaction_options(keyword()) :: keyword()
  def redaction_options(opts) do
    opts
    |> Keyword.put(:redact_credentials, true)
    |> Keyword.put_new(:telemetry, false)
  end

  @spec key_entities() :: {:ok, [atom()]} | {:error, term()}
  def key_entities do
    case Obscura.Profile.fetch(:fast) do
      {:ok, profile} -> {:ok, profile.supported_entities -- [:domain]}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec value_contains_pii?(binary(), key_entities()) :: boolean()
  def value_contains_pii?(_text, :filter_all), do: true
  def value_contains_pii?(text, entities), do: text_contains_pii?(text, [:domain | entities])

  @spec within_budget?(term(), mode()) :: boolean()
  def within_budget?(params, mode) do
    case consume_parameter_term(params, {0, 0, 0, 0, 0}, mode) do
      {:ok, {_nodes, _keys, key_bytes, value_bytes, _analysis_terms}} ->
        mode != :realtime or key_bytes + value_bytes <= @max_realtime_parameter_analysis_bytes

      :error ->
        false
    end
  end

  # Call only on budget-checked data after structured redaction.
  @spec sanitize(term(), key_entities(), mode()) :: term()
  def sanitize(%{__struct__: module}, _key_entities, _mode) when is_atom(module), do: @filtered

  def sanitize(map, key_entities, mode) when is_map(map) do
    map
    |> Enum.with_index(1)
    |> Map.new(fn {{key, value}, index} ->
      {log_safe_key(key, index, key_entities), sanitize_field(key, value, key_entities, mode)}
    end)
  end

  def sanitize(list, key_entities, mode) when is_list(list) do
    cond do
      List.improper?(list) -> @filtered
      flat_charlist?(list) -> log_safe_charlist(list, key_entities)
      mode == :logger and Keyword.keyword?(list) -> sanitize_keyword(list, key_entities)
      true -> Enum.map(list, &sanitize(&1, key_entities, mode))
    end
  end

  def sanitize(value, _key_entities, _mode) when is_binary(value), do: value

  def sanitize(value, key_entities, _mode) when is_number(value) or is_atom(value) do
    if value_contains_pii?(scalar_text(value), key_entities),
      do: @filtered,
      else: value
  end

  def sanitize(_value, _key_entities, _mode), do: @filtered

  # The request handler receives a mutable assign. Recheck credential names
  # even when another plug has replaced the value or Phoenix keeps its parent.
  defp sanitize_field(key, value, key_entities, :request) when value != @filtered do
    if CredentialFields.sensitive?(key),
      do: "[REDACTED]",
      else: sanitize(value, key_entities, :request)
  end

  defp sanitize_field(_key, value, key_entities, mode), do: sanitize(value, key_entities, mode)

  # Only structured Logger metadata has traversed keyword pairs. Never turn
  # generated labels into atoms or collapse duplicate fields into a map.
  defp sanitize_keyword(list, key_entities) do
    for {key, value} <- list, not text_contains_pii?(Atom.to_string(key), key_entities) do
      {key, sanitize(value, key_entities, :logger)}
    end
  end

  defp log_safe_key(key, index, key_entities) when is_binary(key) do
    if String.starts_with?(key, @filtered_key_prefix) or
         text_contains_pii?(key, key_entities) do
      filtered_key(index)
    else
      key
    end
  end

  defp log_safe_key(key, index, key_entities) when is_atom(key) or is_number(key) do
    if text_contains_pii?(scalar_text(key), key_entities), do: filtered_key(index), else: key
  end

  defp log_safe_key(_key, index, _key_entities), do: filtered_key(index)

  defp text_contains_pii?(_text, :filter_all), do: true

  defp text_contains_pii?(text, entities) do
    case Obscura.redact(text,
           profile: :fast,
           entities: entities,
           include_text: false,
           telemetry: false
         ) do
      {:ok, %{text: ^text}} -> false
      {:ok, _redacted} -> true
      {:error, _reason} -> true
    end
  end

  defp filtered_key(index), do: @filtered_key_prefix <> Integer.to_string(index) <> "]"

  defp consume_parameter_term(
         _term,
         {nodes, keys, key_bytes, value_bytes, analysis_terms},
         _mode
       )
       when nodes >= @max_parameter_nodes or keys > @max_parameter_keys or
              key_bytes > @max_parameter_key_bytes or
              value_bytes > @max_parameter_value_bytes or
              analysis_terms > @max_parameter_analysis_terms,
       do: :error

  defp consume_parameter_term(%{__struct__: module}, budget, _mode) when is_atom(module),
    do: consume_parameter_node(budget)

  defp consume_parameter_term(map, budget, mode) when is_map(map) do
    with {:ok, budget} <- consume_parameter_node(budget) do
      Enum.reduce_while(map, {:ok, budget}, fn entry, acc ->
        consume_parameter_entry(entry, acc, mode)
      end)
    end
  end

  defp consume_parameter_term(list, budget, mode) when is_list(list) do
    with {:ok, budget} <- consume_parameter_node(budget) do
      case bounded_charlist_size(list) do
        {:ok, count, size} -> consume_parameter_charlist(count, size, budget)
        :not_charlist -> consume_parameter_list(list, budget, mode)
        :error -> :error
      end
    end
  end

  # Logger already processed binary values with the caller's redaction policy.
  # Only charge for the extra work performed before returning the term.
  defp consume_parameter_term(value, budget, :logger) when is_binary(value),
    do: consume_parameter_node(budget)

  defp consume_parameter_term(value, budget, :realtime) when is_binary(value) do
    with {:ok, budget} <- consume_parameter_node(budget),
         {:ok, budget} <- consume_parameter_value(byte_size(value), budget) do
      consume_parameter_analysis(budget)
    end
  end

  defp consume_parameter_term(value, budget, _mode) when is_binary(value) do
    with {:ok, budget} <- consume_parameter_node(budget) do
      consume_parameter_value(byte_size(value), budget)
    end
  end

  defp consume_parameter_term(value, budget, _mode) when is_atom(value) or is_number(value) do
    with {:ok, size} <- bounded_scalar_size(value),
         {:ok, budget} <- consume_parameter_node(budget),
         {:ok, budget} <- consume_parameter_value(size, budget) do
      consume_parameter_analysis(budget)
    end
  end

  defp consume_parameter_term(value, _budget, :realtime) when is_tuple(value), do: :error
  defp consume_parameter_term(_term, budget, _mode), do: consume_parameter_node(budget)

  defp consume_parameter_entry({key, value}, {:ok, budget}, mode) do
    with {:ok, budget} <- consume_parameter_key(key, budget, mode),
         {:ok, budget} <- consume_parameter_term(value, budget, mode) do
      {:cont, {:ok, budget}}
    else
      :error -> {:halt, :error}
    end
  end

  defp consume_parameter_list([], budget, _mode), do: {:ok, budget}

  # Count potential keyword entries before checking the entire list.
  defp consume_parameter_list([{key, value} | rest], budget, :logger) when is_atom(key) do
    with {:ok, budget} <- consume_parameter_key(key, budget, :logger),
         {:ok, budget} <- consume_parameter_term(value, budget, :logger) do
      consume_parameter_list(rest, budget, :logger)
    end
  end

  defp consume_parameter_list([value | rest], budget, mode) do
    with {:ok, budget} <- consume_parameter_term(value, budget, mode) do
      consume_parameter_list(rest, budget, mode)
    end
  end

  defp consume_parameter_list(_improper, budget, _mode), do: {:ok, budget}

  defp consume_parameter_charlist(count, size, budget) do
    with {:ok, budget} <- consume_parameter_nodes(count, budget),
         {:ok, budget} <- consume_parameter_value(size, budget) do
      consume_parameter_analysis(budget)
    end
  end

  defp consume_parameter_node({nodes, keys, key_bytes, value_bytes, analysis_terms}) do
    budget = {nodes + 1, keys, key_bytes, value_bytes, analysis_terms}
    if elem(budget, 0) > @max_parameter_nodes, do: :error, else: {:ok, budget}
  end

  defp consume_parameter_nodes(count, {nodes, keys, key_bytes, value_bytes, analysis_terms}) do
    budget = {nodes + count, keys, key_bytes, value_bytes, analysis_terms}
    if elem(budget, 0) > @max_parameter_nodes, do: :error, else: {:ok, budget}
  end

  defp consume_parameter_key(key, _budget, :realtime)
       when not is_binary(key) and not is_atom(key) and not is_number(key),
       do: :error

  defp consume_parameter_key(
         key,
         {nodes, keys, key_bytes, value_bytes, analysis_terms},
         _mode
       ) do
    with {:ok, size} <- bounded_key_size(key) do
      budget = {nodes, keys + 1, key_bytes + size, value_bytes, analysis_terms}

      if elem(budget, 1) > @max_parameter_keys or
           elem(budget, 2) > @max_parameter_key_bytes do
        :error
      else
        consume_parameter_key_analysis(key, budget)
      end
    end
  end

  defp consume_parameter_key_analysis(key, budget)
       when is_binary(key) or is_atom(key) or is_number(key),
       do: consume_parameter_analysis(budget)

  defp consume_parameter_key_analysis(_key, budget), do: {:ok, budget}

  defp consume_parameter_value(size, {nodes, keys, key_bytes, value_bytes, analysis_terms}) do
    budget = {nodes, keys, key_bytes, value_bytes + size, analysis_terms}
    if elem(budget, 3) > @max_parameter_value_bytes, do: :error, else: {:ok, budget}
  end

  defp consume_parameter_analysis({nodes, keys, key_bytes, value_bytes, analysis_terms}) do
    budget = {nodes, keys, key_bytes, value_bytes, analysis_terms + 1}
    if elem(budget, 4) > @max_parameter_analysis_terms, do: :error, else: {:ok, budget}
  end

  defp bounded_key_size(key) when is_binary(key), do: {:ok, byte_size(key)}
  defp bounded_key_size(key) when is_atom(key) or is_number(key), do: bounded_scalar_size(key)
  defp bounded_key_size(_key), do: {:ok, 0}

  defp bounded_scalar_size(value) when is_atom(value),
    do: {:ok, value |> Atom.to_string() |> byte_size()}

  defp bounded_scalar_size(value) when is_integer(value) do
    if value > -@max_numeric_magnitude and value < @max_numeric_magnitude,
      do: {:ok, value |> Integer.to_string() |> byte_size()},
      else: :error
  end

  defp bounded_scalar_size(value) when is_float(value),
    do: {:ok, value |> Float.to_string() |> byte_size()}

  defp bounded_charlist_size([]), do: :not_charlist
  defp bounded_charlist_size(list), do: bounded_charlist_size(list, 0, 0)
  defp bounded_charlist_size([], count, size), do: {:ok, count, size}

  defp bounded_charlist_size(_list, count, _size) when count >= @max_parameter_nodes,
    do: :error

  defp bounded_charlist_size([value | rest], count, size) do
    if unicode_codepoint?(value) and is_list(rest) do
      bounded_charlist_size(rest, count + 1, size + utf8_codepoint_size(value))
    else
      :not_charlist
    end
  end

  defp bounded_charlist_size(_improper, _count, _size), do: :not_charlist

  defp utf8_codepoint_size(value) when value <= 0x7F, do: 1
  defp utf8_codepoint_size(value) when value <= 0x7FF, do: 2
  defp utf8_codepoint_size(value) when value <= 0xFFFF, do: 3
  defp utf8_codepoint_size(_value), do: 4

  defp flat_charlist?([]), do: false
  defp flat_charlist?(list), do: Enum.all?(list, &unicode_codepoint?/1)

  defp log_safe_charlist(list, key_entities) do
    if value_contains_pii?(List.to_string(list), key_entities),
      do: @filtered,
      else: list
  end

  defp scalar_text(value) when is_atom(value), do: Atom.to_string(value)
  defp scalar_text(value) when is_number(value), do: to_string(value)

  defp unicode_codepoint?(value) when is_integer(value),
    do: value >= 0 and value <= 0x10FFFF and value not in 0xD800..0xDFFF

  defp unicode_codepoint?(_value), do: false
end
