defmodule Obscura.Anonymizer.Engine do
  @moduledoc """
  Applies anonymization operators to validated byte spans.
  """

  alias Obscura.Analyzer
  alias Obscura.Anonymizer.Coverage
  alias Obscura.Anonymizer.Error
  alias Obscura.Anonymizer.Item
  alias Obscura.Anonymizer.Operator
  alias Obscura.Anonymizer.Privacy
  alias Obscura.Anonymizer.Result
  alias Obscura.Conflict
  alias Obscura.Input
  alias Obscura.Internal.CoverageSpan
  alias Obscura.Internal.Offset
  alias Obscura.Telemetry
  alias Obscura.Vault.Token

  @default_operators %{
    default: %{type: :replace, value: "[REDACTED]"},
    email: %{type: :replace, value: "[EMAIL]"},
    phone: %{type: :replace, value: "[PHONE]"},
    credit_card: %{type: :replace, value: "[CREDIT_CARD]"},
    iban: %{type: :replace, value: "[IBAN]"},
    us_ssn: %{type: :replace, value: "[US_SSN]"},
    ip_address: %{type: :replace, value: "[IP_ADDRESS]"},
    url: %{type: :replace, value: "[URL]"},
    domain: %{type: :replace, value: "[DOMAIN]"}
  }

  @token_option_keys Keyword.keys(Token.default_options())

  @doc false
  def redact(text, analyze_opts, opts) do
    analyze_opts = Coverage.analyzer_options(analyze_opts, opts)

    with {:ok, options} <- Analyzer.Options.prepare(analyze_opts),
         {:ok, operators} <- validate_options(opts),
         {:ok, spans} <- Analyzer.Engine.analyze_prepared(text, options) do
      do_anonymize(text, spans, opts, operators)
    end
  end

  @doc """
  Anonymizes a string using source byte offsets.
  """
  @spec anonymize(String.t(), [map() | struct()], keyword()) ::
          {:ok, Result.t()} | {:error, term()}
  def anonymize(text, spans, opts) when is_binary(text) and is_list(spans) and is_list(opts) do
    with {:ok, operators} <- validate_options(opts),
         do: do_anonymize(text, spans, opts, operators)
  end

  def anonymize(_text, _spans, _opts) do
    {:error,
     Error.new(:invalid_operator_collection,
       field: :options,
       reason: :invalid_anonymize_arguments
     )}
  end

  defp do_anonymize(text, spans, opts, operators) do
    start = System.monotonic_time()
    telemetry? = Keyword.get(opts, :telemetry, true)

    result =
      with :ok <- Input.validate_text(text),
           {:ok, normalized, coverage} <- normalize_spans(text, spans),
           {:ok, resolved} <- resolve_spans(normalized, text, operators, opts, coverage) do
        apply_replacements(Coverage.protect(resolved, coverage), text, operators, opts)
      end

    emit_telemetry(telemetry?, start, result)
    result
  end

  @doc false
  @spec validate_options(keyword()) :: {:ok, map()} | {:error, Error.t()}
  def validate_options(opts), do: validate_options(opts, :check_vault)

  @doc false
  @spec validate_options(keyword(), :check_vault | :defer_vault) ::
          {:ok, map()} | {:error, Error.t()}
  def validate_options(opts, mode) when is_list(opts) do
    with {:ok, operators} <- normalize_operators(Keyword.get(opts, :operators, %{})),
         :ok <- validate_merge_whitespace(operators, opts),
         :ok <- validate_conflict_strategy(operators, opts),
         context = Map.put(validation_context(opts), :defer_vault, mode == :defer_vault),
         :ok <- Operator.validate_configs(operators, context),
         :ok <- validate_token_options(context.token_options) do
      {:ok, operators}
    end
  end

  def validate_options(_opts, _mode) do
    {:error,
     Error.new(:invalid_operator_collection,
       field: :options,
       reason: :expected_keyword_list
     )}
  end

  defp validate_token_options([]), do: :ok

  defp validate_token_options(opts) do
    case Token.validate_options(opts) do
      :ok ->
        :ok

      {:error, reason} ->
        {:error, Error.new(:invalid_operator_option, field: :token_options, reason: reason)}
    end
  end

  defp normalize_operators(operators) when is_map(operators) and map_size(operators) == 0,
    do: {:ok, @default_operators}

  defp normalize_operators(operators) when is_map(operators),
    do: {:ok, Map.put_new(operators, :default, Map.fetch!(@default_operators, :default))}

  defp normalize_operators(_operators) do
    {:error,
     Error.new(:invalid_operator_collection,
       field: :operators,
       reason: :expected_map
     )}
  end

  defp validate_merge_whitespace(operators, opts) do
    value = Keyword.get(opts, :merge_whitespace, Map.get(operators, :merge_whitespace, false))

    if is_boolean(value) do
      :ok
    else
      {:error,
       Error.new(:invalid_operator_option,
         field: :merge_whitespace,
         reason: :expected_boolean
       )}
    end
  end

  defp validate_conflict_strategy(operators, opts) do
    strategy = conflict_strategy(operators, opts, :aggressive)

    if strategy in [
         false,
         :none,
         :aggressive,
         :prefer_longer,
         :prefer_higher_confidence,
         :presidio_like
       ] do
      :ok
    else
      {:error,
       Error.new(:invalid_operator_option,
         field: :conflict_strategy,
         reason: :unsupported_conflict_strategy
       )}
    end
  end

  defp validation_context(opts) do
    %{
      vault: Keyword.get(opts, :vault),
      token_options: Keyword.take(opts, @token_option_keys)
    }
  end

  defp conflict_strategy(operators, opts, fallback) do
    Keyword.get(opts, :conflict_strategy, Map.get(operators, :conflict_policy, fallback))
  end

  defp resolve_spans(spans, text, operators, opts, coverage) do
    merge =
      if Keyword.get(opts, :merge_whitespace, Map.get(operators, :merge_whitespace, false)),
        do: {:merge, coverage},
        else: :separate

    strategy = conflict_strategy(operators, opts, :implicit)

    with {:ok, planned} <-
           Privacy.plan(spans, text, operators, strategy, Keyword.get(opts, :vault)) do
      select_spans(planned, text, operators, strategy, merge)
    end
  end

  defp select_spans(spans, text, operators, strategy, merge) do
    case strategy do
      :implicit ->
        with {:ok, resolved} <- Coverage.resolve(spans, operators, :implicit) do
          {:ok, maybe_merge_whitespace(resolved, text, merge)}
        end

      strategy when strategy in [:none, false, :presidio_like] ->
        spans
        |> maybe_merge_whitespace(text, merge)
        |> Conflict.resolve(strategy)
        |> Coverage.resolve(operators, strategy)

      strategy ->
        {:ok, spans |> maybe_merge_whitespace(text, merge) |> Conflict.resolve(strategy)}
    end
  end

  # Freeze the coverage obligation before any reader, overlap or merge
  # decision. The final pass fills gaps once, under every policy.
  defp normalize_spans(text, spans) do
    Enum.reduce_while(spans, {:ok, [], []}, fn span, {:ok, acc, coverage} ->
      with {:ok, normalized} <- normalize_span(span),
           {:ok, ranges} <- coverage_ranges(span, text),
           :ok <- Offset.validate_span(text, offset_validation_span(normalized)) do
        required = CoverageSpan.new(normalized.byte_start, normalized.byte_end)
        {:cont, {:ok, [normalized | acc], [required | ranges ++ coverage]}}
      else
        {:error, reason} ->
          {:halt, {:error, {:invalid_span, sanitize_span_error(reason)}}}
      end
    end)
    |> case do
      {:ok, normalized, coverage} -> {:ok, Enum.reverse(normalized), coverage}
      {:error, reason} -> {:error, reason}
    end
  end

  # Plain supplied maps remain literal spans. Analyzer results carry
  # validated byte ranges, never an operator or source data.
  defp coverage_ranges(%Analyzer.Result{coverage: spans}, text) do
    if CoverageSpan.valid?(spans, text), do: {:ok, spans}, else: {:error, :invalid_coverage}
  end

  defp coverage_ranges(_, _), do: {:ok, []}

  defp offset_validation_span(span) do
    Map.take(span, [:byte_start, :byte_end, :char_start, :char_end])
  end

  defp normalize_span(span) when is_map(span) do
    start = Map.get(span, :start, Map.get(span, :byte_start))
    end_offset = Map.get(span, :end, Map.get(span, :byte_end))
    value = Map.get(span, :value, Map.get(span, :text))

    case Map.get(span, :entity) do
      entity when is_atom(entity) and not is_nil(entity) ->
        {:ok,
         %{
           entity: entity,
           recognizer: if(is_struct(span, Analyzer.Result), do: Map.get(span, :recognizer)),
           coverage: if(is_struct(span, Analyzer.Result), do: span.coverage, else: []),
           start: start,
           end: end_offset,
           byte_start: start,
           byte_end: end_offset,
           char_start: Map.get(span, :char_start),
           char_end: Map.get(span, :char_end),
           value: value,
           score: Map.get(span, :score, 1.0),
           source_entity: Map.get(span, :source_entity),
           metadata: Map.get(span, :metadata, %{})
         }}

      _invalid ->
        {:error, :invalid_entity}
    end
  end

  defp normalize_span(_span), do: {:error, :expected_map}

  defp sanitize_span_error({:value_mismatch, _details}), do: :value_mismatch
  defp sanitize_span_error(reason) when is_atom(reason), do: reason

  defp sanitize_span_error(reason) when is_tuple(reason) do
    reason
    |> Tuple.to_list()
    |> Enum.map(fn
      value when is_atom(value) or is_integer(value) -> value
      _value -> :invalid
    end)
    |> List.to_tuple()
  end

  defp maybe_merge_whitespace(spans, _text, :separate), do: spans

  defp maybe_merge_whitespace(spans, text, {:merge, coverage}) do
    spans
    |> Enum.sort_by(&{&1.byte_start, &1.byte_end})
    |> Enum.reduce([], &merge_whitespace_span(text, coverage, &1, &2))
    |> Enum.reverse()
  end

  defp merge_whitespace_span(_text, _coverage, span, []), do: [span]

  defp merge_whitespace_span(text, coverage, span, [previous | rest] = acc) do
    between = Offset.slice_bytes(text, previous.byte_end, span.byte_start)

    # Joining two detections must not give their reader an intervening
    # coverage-only range, even when that range consists of whitespace.
    if mergeable_whitespace_spans?(previous, span, between) and
         not Enum.any?(
           coverage,
           &(&1.byte_start < span.byte_start and &1.byte_end > previous.byte_end)
         ) do
      [merge_spans(previous, span) | rest]
    else
      [span | acc]
    end
  end

  defp mergeable_whitespace_spans?(previous, span, between) do
    previous.entity == span.entity and
      Map.get(previous, :coverage_operator) == Map.get(span, :coverage_operator) and
      whitespace_slice?(between)
  end

  defp merge_spans(previous, span) do
    %{
      previous
      | end: span.end,
        byte_end: span.byte_end,
        value: nil,
        metadata: Map.put(previous.metadata, :merged, true)
    }
  end

  defp whitespace_slice?({:ok, value}), do: String.trim(value) == ""
  defp whitespace_slice?({:error, _reason}), do: false

  # Flattening a single iodata element can return the original slice.
  defp apply_replacements([], text, _operators, _opts) do
    {:ok, %Result{text: Input.detach_text(text), items: [], status: :ran}}
  end

  defp apply_replacements(spans, text, operators, opts) do
    sorted_spans = Enum.sort_by(spans, &{&1.byte_start, &1.byte_end})
    multiple_replacements? = multiple_replacements?(sorted_spans)

    sorted_spans
    |> Enum.reduce_while({[], [], 0, 0}, fn span, {parts, items, source_cursor, output_cursor} ->
      {:ok, prefix} = Offset.slice_bytes(text, source_cursor, span.byte_start)
      {:ok, source_value} = Offset.slice_bytes(text, span.byte_start, span.byte_end)
      operator_config = Coverage.operator_for(span, operators)
      context = operator_context(span, opts)

      case Operator.apply(source_value, operator_config, context) do
        {:error, reason} ->
          {:halt, {:error, reason}}

        {operator_type, replacement, operator_metadata} ->
          replacement_start = output_cursor + byte_size(prefix)
          replacement_end = replacement_start + byte_size(replacement)

          item = %Item{
            entity: span.entity,
            operator: operator_type,
            source_byte_start: span.byte_start,
            source_byte_end: span.byte_end,
            replacement_byte_start: replacement_start,
            replacement_byte_end: replacement_end,
            replacement: replacement,
            metadata: item_metadata(span.metadata, operator_metadata, multiple_replacements?)
          }

          {:cont,
           {
             [replacement, prefix | parts],
             [item | items],
             span.byte_end,
             replacement_end
           }}
      end
    end)
    |> case do
      {:error, reason} -> {:error, reason}
      state -> {:ok, finalize_result(state, text)}
    end
  end

  defp operator_context(span, opts) do
    %{
      entity: span.entity,
      span: span,
      opts: opts,
      vault: Keyword.get(opts, :vault),
      token_options: Keyword.take(opts, @token_option_keys)
    }
  end

  defp multiple_replacements?([_, _ | _rest]), do: true
  defp multiple_replacements?(_spans), do: false

  defp item_metadata(span_metadata, operator_metadata, true) do
    span_metadata
    |> Map.put_new(:replacement_order, :right_to_left)
    |> Map.merge(operator_metadata)
  end

  defp item_metadata(span_metadata, operator_metadata, false) do
    Map.merge(span_metadata, operator_metadata)
  end

  defp finalize_result({parts, items, source_cursor, _output_cursor}, text) do
    {:ok, suffix} = Offset.slice_bytes(text, source_cursor, byte_size(text))

    %Result{
      text: IO.iodata_to_binary(Enum.reverse([suffix | parts])),
      items: Enum.reverse(items),
      status: :ran
    }
  end

  defp emit_telemetry(telemetry?, start, {:ok, result}) do
    Telemetry.execute(
      telemetry?,
      [:obscura, :anonymize, :stop],
      %{duration: System.monotonic_time() - start},
      %{status: result.status, input_type: :string, result_count: length(result.items)}
    )
  end

  defp emit_telemetry(telemetry?, start, {:error, _reason}) do
    Telemetry.execute(
      telemetry?,
      [:obscura, :anonymize, :stop],
      %{duration: System.monotonic_time() - start},
      %{status: :error, input_type: :string, result_count: 0}
    )
  end
end
