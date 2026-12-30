defmodule Obscura.Structured.Engine do
  @moduledoc """
  Recursive structured redaction engine.
  """

  alias Obscura.Anonymizer
  alias Obscura.Anonymizer.Error
  alias Obscura.Input
  alias Obscura.Internal.RedactionOptions
  alias Obscura.Structured.FieldPolicies
  alias Obscura.Structured.Item
  alias Obscura.Structured.Path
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

      walk_struct(struct, path, opts, length(path), policies)
    end
  end

  defp normalize_opts(opts) do
    with {:ok, _} <- Anonymizer.validate_options(RedactionOptions.anonymizer(opts)),
         {:ok, fields} <- FieldPolicies.new(Keyword.get(opts, :field_policies, %{}), opts),
         :ok <- validate_boolean_option(opts, :traverse_structs, false),
         :ok <- validate_boolean_option(opts, :preserve_structs, true),
         :ok <- validate_boolean_option(opts, :dry_run, false),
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

  defp walk(value, path, opts, depth) do
    if depth > opts[:max_depth] do
      {:error, :max_depth_exceeded}
    else
      walk_value(value, path, opts, depth)
    end
  end

  defp walk_value(value, path, opts, _depth) when is_binary(value) do
    with :ok <- Input.validate_text(value) do
      redact_leaf(value, path, opts)
    end
  end

  defp walk_value(value, path, opts, depth) when is_list(value) do
    cond do
      List.improper?(value) -> {:error, :improper_list}
      Keyword.keyword?(value) -> walk_keyword(value, path, opts, depth)
      true -> walk_list(value, path, opts, depth)
    end
  end

  defp walk_value(%module{} = value, path, opts, depth) do
    cond do
      module in @opaque_structs ->
        {:ok, value, []}

      Keyword.get(opts, :skip_protocol, false) or
          Obscura.Redactable.impl_for(value) == Obscura.Redactable.Any ->
        maybe_walk_struct(value, path, opts, depth)

      true ->
        Obscura.Redactable.redact(value, Keyword.put(opts, :path, path))
    end
  end

  defp walk_value(value, path, opts, depth) when is_map(value),
    do: walk_map(value, path, opts, depth, opts[:field_policies])

  defp walk_value(value, _path, _opts, _depth), do: {:ok, value, []}

  defp redact_leaf(value, path, opts) do
    analyze_opts = opts |> RedactionOptions.analyzer() |> Keyword.put_new(:telemetry, false)
    anonymize_opts = RedactionOptions.anonymizer(opts)

    with {:ok, result} <- Anonymizer.Engine.redact(value, analyze_opts, anonymize_opts) do
      items = Enum.map(result.items, &structured_item(path, &1))
      {:ok, maybe_replace(value, result.text, opts), items}
    end
  end

  defp apply_full_operator(value, path, operator_config, opts) do
    span = %{
      entity: Map.get(operator_config, :entity, :field),
      byte_start: 0,
      byte_end: byte_size(value),
      value: value,
      metadata: %{}
    }

    operator_opts = FieldPolicies.operator_options(operator_config, opts)

    with {:ok, result} <- Anonymizer.anonymize(value, [span], operator_opts) do
      items = Enum.map(result.items, &structured_item(path, &1))
      {:ok, maybe_replace(value, result.text, opts), items}
    end
  end

  defp walk_keyword(keyword, path, opts, depth) do
    keyword
    |> Enum.reduce_while({:ok, [], []}, fn {key, value}, {:ok, acc, items} ->
      child_path = Path.append(path, key)
      policy = FieldPolicies.fetch(opts[:field_policies], key)

      case map_field(policy, value, child_path, opts, depth) do
        {:drop, item} ->
          {:cont, {:ok, acc, items ++ [item]}}

        {:ok, redacted, child_items} ->
          {:cont, {:ok, acc ++ [{key, redacted}], items ++ child_items}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
  end

  defp walk_list(list, path, opts, depth) do
    list
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, [], []}, fn {value, index}, {:ok, acc, items} ->
      case walk(value, Path.append(path, index), opts, depth + 1) do
        {:ok, redacted, child_items} -> {:cont, {:ok, acc ++ [redacted], items ++ child_items}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp walk_map(map, path, opts, depth, policies) do
    map
    |> Enum.reduce_while({:ok, %{}, []}, fn {key, value}, {:ok, acc, items} ->
      child_path = Path.append(path, key)
      policy = FieldPolicies.fetch(policies, key)

      case map_field(policy, value, child_path, opts, depth) do
        {:drop, item} ->
          {:cont, {:ok, acc, items ++ [item]}}

        {:ok, redacted, child_items} ->
          {:cont, {:ok, Map.put(acc, key, redacted), items ++ child_items}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
  end

  defp walk_struct(struct, path, opts, depth, policies) do
    with {:ok, redacted, items} <- walk_map(Map.from_struct(struct), path, opts, depth, policies) do
      if opts[:preserve_structs] do
        {:ok, struct(struct.__struct__, redacted), items}
      else
        {:ok, redacted, items}
      end
    end
  end

  defp maybe_walk_struct(value, path, opts, depth) do
    if opts[:traverse_structs] do
      walk_struct(value, path, opts, depth, opts[:field_policies])
    else
      {:ok, value, []}
    end
  end

  defp map_field(:drop, value, path, _opts, _depth) do
    {:drop, full_value_item(path, :field, :drop, inspect_type(value), "", %{dropped: true})}
  end

  defp map_field(:keep, value, _path, _opts, _depth), do: {:ok, value, []}

  defp map_field({:replace, replacement}, value, path, _opts, _depth) do
    item = full_value_item(path, :field, :replace, inspect_type(value), replacement, %{})
    {:ok, replacement, [item]}
  end

  defp map_field(:traverse, value, path, opts, depth), do: walk(value, path, opts, depth + 1)

  defp map_field({kind, _}, value, _path, _opts, _depth)
       when kind in [:operator, :entity] and not is_binary(value),
       do: invalid_structured_option(:field_policies, :expected_binary)

  defp map_field({:entity, entity}, value, path, opts, depth),
    do: walk(value, path, Keyword.put(opts, :entities, [entity]), depth + 1)

  defp map_field({:operator, config}, value, path, opts, _depth),
    do: apply_full_operator(value, path, config, opts)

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

  defp full_value_item(path, entity, operator, source_value, replacement, metadata) do
    %Item{
      path: path,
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
