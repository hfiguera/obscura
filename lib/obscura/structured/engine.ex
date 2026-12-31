defmodule Obscura.Structured.Engine do
  @moduledoc """
  Recursive structured redaction engine.
  """

  alias Obscura.Analyzer.Options, as: AnalyzerOptions
  alias Obscura.Anonymizer
  alias Obscura.Anonymizer.Error
  alias Obscura.Input
  alias Obscura.Internal.RedactionOptions
  alias Obscura.Structured.FieldPolicies
  alias Obscura.Structured.Item
  alias Obscura.Structured.Result
  alias Obscura.Telemetry

  @opaque_structs [Date, Time, NaiveDateTime, DateTime, URI, Regex, MapSet, Range]

  @doc """
  Redacts structured data.
  """
  @spec redact(term(), keyword()) :: {:ok, Result.t()} | {:error, term()}
  def redact(data, opts) when is_list(opts) do
    start = System.monotonic_time()
    telemetry? = Keyword.get(opts, :telemetry, true)

    result =
      with {:ok, opts} <- normalize_opts(opts) do
        walk(data, [], opts, 0)
      end

    case result do
      {:ok, redacted, items} ->
        Telemetry.execute(
          telemetry?,
          [:obscura, :structured, :redact, :stop],
          %{duration: System.monotonic_time() - start},
          %{status: :ok, input_type: input_type(data), result_count: length(items)}
        )

        {:ok, %Result{data: redacted, items: items, status: :ran}}

      {:error, reason} ->
        Telemetry.execute(
          telemetry?,
          [:obscura, :structured, :redact, :stop],
          %{duration: System.monotonic_time() - start},
          %{status: :error, input_type: input_type(data), result_count: 0}
        )

        {:error, reason}
    end
  end

  # Enter the derived struct directly. Only this node has already dispatched
  # through the protocol. Children must resolve their own implementations.
  @doc false
  @spec redact_derived(struct(), term(), keyword()) ::
          {:ok, term(), [Item.t()]} | {:error, term()}
  def redact_derived(struct, fields, opts) do
    path = Keyword.get(opts, :path, [])

    with {:ok, opts} <- normalize_opts(opts),
         {:ok, local} <- FieldPolicies.new(fields, opts) do
      policies = Map.merge(opts[:field_policies], local)
      descendants = FieldPolicies.for_descendants(opts[:field_policies], local)

      opts =
        opts
        |> Keyword.put(:field_policies, descendants)
        |> Keyword.put(:traverse_structs, true)

      walk_struct(struct, Enum.reverse(path), opts, length(path), policies)
    end
  end

  defp normalize_opts(opts) do
    with {:ok, _} <- AnalyzerOptions.prepare(RedactionOptions.analyzer(opts)),
         {:ok, _} <- Anonymizer.validate_options(RedactionOptions.anonymizer(opts)),
         {:ok, fields} <- FieldPolicies.new(Keyword.get(opts, :field_policies, %{}), opts),
         :ok <- validate_boolean_option(opts, :traverse_structs, false),
         :ok <- validate_boolean_option(opts, :preserve_structs, true),
         :ok <- validate_boolean_option(opts, :dry_run, false),
         :ok <- validate_boolean_option(opts, :redact_credentials, false),
         :ok <- validate_boolean_option(opts, :skip_protocol, false),
         :ok <- validate_max_depth(Keyword.get(opts, :max_depth, 20)) do
      {:ok,
       opts
       |> Keyword.put(:field_policies, fields)
       |> Keyword.put_new(:traverse_structs, false)
       |> Keyword.put_new(:preserve_structs, true)
       |> Keyword.put_new(:max_depth, 20)
       |> Keyword.put_new(:dry_run, false)}
    end
  end

  defp validate_boolean_option(opts, key, default) do
    if is_boolean(Keyword.get(opts, key, default)) do
      :ok
    else
      invalid_structured_option(key, :expected_boolean)
    end
  end

  defp validate_max_depth(max_depth) when is_integer(max_depth) and max_depth >= 0, do: :ok

  defp validate_max_depth(_max_depth),
    do: invalid_structured_option(:max_depth, :expected_non_negative_integer)

  defp invalid_structured_option(field, reason) do
    {:error, Error.new(:invalid_operator_option, field: field, reason: reason)}
  end

  # Extending a reversed path costs one list cell. Materialize the public
  # root-first path only for reported items and calls to the protocol.
  defp walk(value, rev_path, opts, depth) do
    if depth > opts[:max_depth] do
      {:error, :max_depth_exceeded}
    else
      walk_value(value, rev_path, opts, depth)
    end
  end

  defp walk_value(value, rev_path, opts, _depth) when is_binary(value) do
    with :ok <- Input.validate_text(value) do
      redact_leaf(value, rev_path, opts)
    end
  end

  defp walk_value(value, rev_path, opts, depth) when is_list(value) do
    cond do
      List.improper?(value) -> {:error, :improper_list}
      Keyword.keyword?(value) -> walk_fields(value, rev_path, opts, depth, opts[:field_policies])
      true -> walk_list(value, rev_path, opts, depth)
    end
  end

  defp walk_value(%module{} = value, rev_path, opts, depth) do
    cond do
      module in @opaque_structs ->
        {:ok, value, []}

      Keyword.get(opts, :skip_protocol, false) or
          Obscura.Redactable.impl_for(value) == Obscura.Redactable.Any ->
        maybe_walk_struct(value, rev_path, opts, depth)

      true ->
        Obscura.Redactable.redact(value, Keyword.put(opts, :path, Enum.reverse(rev_path)))
    end
  end

  defp walk_value(value, rev_path, opts, depth) when is_map(value),
    do: walk_fields(value, rev_path, opts, depth, opts[:field_policies])

  defp walk_value(value, _rev_path, _opts, _depth), do: {:ok, value, []}

  defp redact_leaf(value, rev_path, opts) do
    analyze_opts = opts |> RedactionOptions.analyzer() |> Keyword.put_new(:telemetry, false)
    anonymize_opts = RedactionOptions.anonymizer(opts)

    with {:ok, result} <- Anonymizer.Engine.redact(value, analyze_opts, anonymize_opts) do
      items = structured_items(rev_path, result.items)
      {:ok, maybe_replace(value, result.text, opts), items}
    end
  end

  defp apply_full_operator(value, rev_path, operator_config, opts) do
    span = %{
      entity: Map.get(operator_config, :entity, :field),
      byte_start: 0,
      byte_end: byte_size(value),
      value: value,
      metadata: %{}
    }

    operator_opts = FieldPolicies.operator_options(operator_config, opts)

    with {:ok, result} <- Anonymizer.anonymize(value, [span], operator_opts) do
      items = structured_items(rev_path, result.items)
      {:ok, maybe_replace(value, result.text, opts), items}
    end
  end

  # Visit siblings left to right for callbacks and vault allocation. Accumulate
  # output backwards, reversing only the new child's items into the accumulator.
  defp walk_list(list, rev_path, opts, depth) do
    list
    |> Enum.reduce_while({:ok, [], [], 0}, fn value, {:ok, values, items, index} ->
      case walk(value, [index | rev_path], opts, depth + 1) do
        {:ok, redacted, child_items} ->
          {:cont, {:ok, [redacted | values], Enum.reverse(child_items, items), index + 1}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
    |> finish_walk()
  end

  defp walk_fields(fields, rev_path, opts, depth, policies) do
    initial = if is_map(fields), do: %{}, else: []
    redact_credentials? = Keyword.get(opts, :redact_credentials, false)

    fields
    |> Enum.reduce_while({:ok, initial, []}, fn {key, value}, {:ok, values, items} ->
      policy = FieldPolicies.fetch(policies, key, redact_credentials?)

      case map_field(policy, value, [key | rev_path], opts, depth) do
        {:drop, item} ->
          {:cont, {:ok, values, [item | items]}}

        {:ok, redacted, child_items} ->
          values = put_field(values, key, redacted)
          {:cont, {:ok, values, Enum.reverse(child_items, items)}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
    |> finish_walk()
  end

  defp put_field(map, key, value) when is_map(map), do: Map.put(map, key, value)
  defp put_field(keyword, key, value), do: [{key, value} | keyword]

  defp finish_walk({:error, _} = error), do: error
  defp finish_walk({:ok, values, items, _index}), do: finish_walk({:ok, values, items})
  defp finish_walk({:ok, map, items}) when is_map(map), do: {:ok, map, Enum.reverse(items)}
  defp finish_walk({:ok, list, items}), do: {:ok, Enum.reverse(list), Enum.reverse(items)}

  defp walk_struct(struct, rev_path, opts, depth, policies) do
    with {:ok, redacted, items} <-
           walk_fields(Map.from_struct(struct), rev_path, opts, depth, policies) do
      if opts[:preserve_structs] do
        {:ok, struct(struct.__struct__, redacted), items}
      else
        {:ok, redacted, items}
      end
    end
  end

  defp maybe_walk_struct(value, rev_path, opts, depth) do
    if opts[:traverse_structs] do
      walk_struct(value, rev_path, opts, depth, opts[:field_policies])
    else
      {:ok, value, []}
    end
  end

  defp map_field(:drop, value, rev_path, _opts, _depth) do
    {:drop, full_value_item(rev_path, :field, :drop, inspect_type(value), "", %{dropped: true})}
  end

  defp map_field(:keep, value, _rev_path, _opts, _depth), do: {:ok, value, []}

  defp map_field({:replace, replacement}, value, rev_path, _opts, _depth) do
    item = full_value_item(rev_path, :field, :replace, inspect_type(value), replacement, %{})
    {:ok, replacement, [item]}
  end

  defp map_field(:traverse, value, rev_path, opts, depth),
    do: walk(value, rev_path, opts, depth + 1)

  defp map_field({kind, _}, value, _rev_path, _opts, _depth)
       when kind in [:operator, :entity] and not is_binary(value),
       do: invalid_structured_option(:field_policies, :expected_binary)

  defp map_field({:entity, entity}, value, rev_path, opts, depth),
    do: walk(value, rev_path, Keyword.put(opts, :entities, [entity]), depth + 1)

  defp map_field({:operator, config}, value, rev_path, opts, _depth),
    do: apply_full_operator(value, rev_path, config, opts)

  defp structured_items(_rev_path, []), do: []

  defp structured_items(rev_path, items) do
    path = Enum.reverse(rev_path)
    Enum.map(items, &structured_item(path, &1))
  end

  defp structured_item(path, item) do
    %Item{
      path: path,
      entity: item.entity,
      operator: item.operator,
      source_byte_start: item.source_byte_start,
      source_byte_end: item.source_byte_end,
      replacement: item.replacement,
      metadata: item.metadata
    }
  end

  defp full_value_item(rev_path, entity, operator, source_value, replacement, metadata) do
    %Item{
      path: Enum.reverse(rev_path),
      entity: entity,
      operator: operator,
      source_byte_start: 0,
      source_byte_end: byte_size(source_value),
      replacement: replacement,
      metadata: metadata
    }
  end

  defp maybe_replace(original, replacement, opts) do
    if opts[:dry_run], do: original, else: replacement
  end

  defp inspect_type(value) when is_binary(value), do: value
  defp inspect_type(_value), do: ""

  defp input_type(value) when is_map(value), do: :map
  defp input_type(value) when is_list(value), do: :list
  defp input_type(value) when is_binary(value), do: :string
  defp input_type(_value), do: :term
end
