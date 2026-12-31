defmodule Obscura.Analyzer.Engine do
  @moduledoc """
  Coordinates recognizers, filtering, scoring, and conflict resolution.
  """

  alias Obscura.AllowList
  alias Obscura.Analyzer.Explanation
  alias Obscura.Analyzer.Options
  alias Obscura.Analyzer.Result
  alias Obscura.Conflict
  alias Obscura.Context
  alias Obscura.Input
  alias Obscura.Internal.CoverageSpan
  alias Obscura.Internal.Offset
  alias Obscura.Internal.ResultText
  alias Obscura.Internal.StageDiagnostics
  alias Obscura.NLP.Engine, as: NLPEngine
  alias Obscura.Recognizer.Address
  alias Obscura.Recognizer.DenyList
  alias Obscura.Recognizer.Deterministic
  alias Obscura.Recognizer.Fields
  alias Obscura.Recognizer.Location
  alias Obscura.Recognizer.PatternDefinition
  alias Obscura.Recognizer.Postal
  alias Obscura.Recognizer.Registry
  alias Obscura.Telemetry

  @built_in_recognizers Registry.built_ins()
  @context_word_metadata_keys [:context_words, :negative_context_words, :weak_context_words]
  @context_boolean_metadata_keys [
    :context_matched,
    :negative_context_matched,
    :negative_context_reject,
    :requires_context,
    :weak_context_matched
  ]
  @context_number_metadata_keys [:context_min_score]

  @doc """
  Runs built-in recognizers for a string.
  """
  @spec analyze(String.t(), keyword()) :: {:ok, [Obscura.Analyzer.Result.t()]} | {:error, term()}
  def analyze(text, opts) when is_binary(text) and is_list(opts) do
    with {:ok, options} <- Options.prepare(opts), do: analyze_prepared(text, options)
  end

  @doc false
  @spec analyze_prepared(String.t(), Options.t()) :: {:ok, [Result.t()]} | {:error, term()}
  def analyze_prepared(text, %Options{} = options) do
    with :ok <- Input.validate_text(text),
         {:ok, options} <- maybe_detect_language(text, options),
         {:ok, recognizers} <- fetch_recognizers(options),
         {:ok, artifacts} <- artifacts_for_text(text, options),
         options = %{options | nlp_artifacts: artifacts},
         {:ok, raw_results} <-
           StageDiagnostics.measure(:recognizer_execution, fn ->
             recognizers
             |> share_postal(options, text)
             |> run_recognizers(text, options)
           end) do
      start = System.monotonic_time()

      Telemetry.execute(
        options.telemetry,
        [:obscura, :analyze, :start],
        %{},
        telemetry_metadata(options, :start, 0)
      )

      results = post_process(raw_results, text, options)
      StageDiagnostics.metadata(:result_count, length(results))

      Telemetry.execute(
        options.telemetry,
        [:obscura, :analyze, :stop],
        %{duration: elapsed_native(start)},
        telemetry_metadata(options, :ok, length(results))
      )

      {:ok, results}
    end
  end

  @doc """
  Runs recognizers across many strings while preserving input order.
  """
  @spec analyze_many([String.t()], keyword()) ::
          {:ok, [[Obscura.Analyzer.Result.t()]]} | {:error, term()}
  def analyze_many(texts, opts) when is_list(texts) and is_list(opts) do
    start = System.monotonic_time()

    with {:ok, options} <- Options.prepare(opts),
         :ok <- validate_texts(texts),
         {:ok, recognizers} <- fetch_recognizers(options),
         {:ok, results} <- analyze_many_by_language(texts, options, recognizers) do
      Telemetry.execute(
        options.telemetry,
        [:obscura, :analyzer, :analyze_many, :stop],
        %{duration: elapsed_native(start)},
        %{
          status: :ok,
          input_count: length(texts),
          result_count: results |> List.flatten() |> length(),
          entities: options.entities,
          profile: options.profile,
          requested_profile: options.requested_profile
        }
      )

      {:ok, results}
    end
  end

  defp fetch_recognizers(options) do
    Registry.fetch(options.entities,
      profile: options.profile,
      requested_profile: options.requested_profile,
      recognizers: options.recognizers,
      deny_lists: options.deny_lists,
      built_ins: options.built_ins
    )
  end

  defp validate_texts(texts) do
    Input.validate_texts(texts)
  end

  defp analyze_many_by_language(texts, %{detect_language: false} = options, recognizers) do
    analyze_batch(texts, options, recognizers)
  end

  defp analyze_many_by_language(texts, options, recognizers) do
    with {:ok, languages} <- detect_languages(texts, options),
         {:ok, provided_artifacts} <- provided_batch_artifacts(texts, options) do
      batches =
        texts
        |> Enum.zip(languages)
        |> Enum.with_index()
        |> Enum.group_by(fn {{_text, language}, _index} -> language end)
        |> Enum.sort_by(fn {_language, [{_row, index} | _rest]} -> index end)

      analyze_language_batches(batches, options, recognizers, provided_artifacts)
    end
  end

  defp analyze_language_batches(batches, options, recognizers, provided_artifacts) do
    Enum.reduce_while(batches, {:ok, []}, fn {language, rows}, {:ok, acc} ->
      {texts, indexes} =
        Enum.unzip(Enum.map(rows, fn {{text, _language}, index} -> {text, index} end))

      batch_options = %{
        options
        | language: language,
          nlp_artifacts: select_batch_artifacts(provided_artifacts, indexes)
      }

      case analyze_batch(texts, batch_options, recognizers) do
        {:ok, results} -> {:cont, {:ok, [Enum.zip(indexes, results) | acc]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, batches} ->
        results =
          batches
          |> Enum.concat()
          |> Enum.sort_by(&elem(&1, 0))
          |> Enum.map(&elem(&1, 1))

        {:ok, results}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp detect_languages(texts, options) do
    Enum.reduce_while(texts, {:ok, []}, fn text, {:ok, acc} ->
      case maybe_detect_language(text, options) do
        {:ok, detected} -> {:cont, {:ok, [detected.language | acc]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, languages} -> {:ok, Enum.reverse(languages)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp provided_batch_artifacts(_texts, %{nlp_artifacts: nil}), do: {:ok, nil}

  defp provided_batch_artifacts(texts, options) do
    with {:ok, artifacts} <- NLPEngine.build_many(texts, Options.to_keyword(options)) do
      {:ok, List.to_tuple(artifacts)}
    end
  end

  defp select_batch_artifacts(nil, _indexes), do: nil
  defp select_batch_artifacts(artifacts, indexes), do: Enum.map(indexes, &elem(artifacts, &1))

  defp analyze_batch(texts, options, recognizers) do
    with {:ok, artifacts_by_text} <- artifacts_for_many(texts, options),
         recognizers =
           share_postal(recognizers, options, texts),
         {:ok, results_by_text} <-
           run_many_recognizers(recognizers, texts, options, artifacts_by_text) do
      results =
        texts
        |> Enum.zip(results_by_text)
        |> Enum.zip(artifacts_by_text)
        |> Enum.map(fn {{text, results}, artifacts} ->
          post_process(results, text, %{options | nlp_artifacts: artifacts})
        end)

      {:ok, results}
    end
  end

  # Bind records only to the two built-ins, in their original positions.
  # Keep them out of caller-supplied options, callbacks and prepared runtimes.
  defp share_postal(recognizers, options, input) do
    if Location in recognizers and Address in recognizers and
         Deterministic.enabled?([profile: options.profile], :location) and
         Deterministic.enabled?([profile: options.profile], :street_address) do
      records =
        if is_binary(input),
          do: Postal.inline_records(input),
          else: Enum.map(input, &Postal.inline_records/1)

      Enum.map(recognizers, fn
        module when module in [Address, Location] -> {:postal, module, records}
        recognizer -> recognizer
      end)
    else
      recognizers
    end
  rescue
    # Let the existing recognizer boundary handle a parser failure with
    # its original error attribution and callback ordering.
    _error -> recognizers
  end

  defp run_recognizers(recognizers, text, %{parallel_recognizers: true} = options) do
    recognizers
    |> Task.async_stream(&run_recognizer(&1, text, options),
      max_concurrency: max(length(recognizers), 1),
      on_timeout: :kill_task,
      ordered: true,
      timeout: options.recognizer_timeout
    )
    |> Enum.reduce_while({:ok, []}, fn
      {:ok, {:ok, results}}, {:ok, acc} ->
        {:cont, {:ok, acc ++ results}}

      {:ok, {:error, reason}}, {:ok, _acc} ->
        {:halt, {:error, reason}}

      {:exit, _reason}, {:ok, _acc} ->
        {:halt, {:error, {:recognizer_failed, :parallel, :exit}}}
    end)
  end

  defp run_recognizers(recognizers, text, options) do
    Enum.reduce_while(recognizers, {:ok, []}, fn recognizer, {:ok, acc} ->
      case run_recognizer(recognizer, text, options) do
        {:ok, results} -> {:cont, {:ok, acc ++ results}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp run_recognizer({:postal, module, records}, text, options) do
    run_builtin_recognizer(module, text, Options.to_keyword(options), false, records)
  end

  defp run_recognizer(%PatternDefinition{} = definition, text, options) do
    case PatternDefinition.analyze(definition, text, Options.to_keyword(options)) do
      {:error, :invalid_callback_result} ->
        callback_result_error(pattern_definition_name(definition))

      results ->
        validate_callback_results(results, text, pattern_definition_name(definition))
    end
  rescue
    _error ->
      {:error, {:recognizer_failed, pattern_definition_name(definition), :exception}}
  catch
    :throw, _reason ->
      {:error, {:recognizer_failed, pattern_definition_name(definition), :throw}}

    :exit, _reason ->
      {:error, {:recognizer_failed, pattern_definition_name(definition), :exit}}
  end

  defp run_recognizer({:deny_list, deny_lists}, text, options) do
    text
    |> DenyList.analyze(deny_lists, Options.to_keyword(options))
    |> validate_callback_results(text, :deny_list)
  end

  defp run_recognizer({module, recognizer_opts}, text, options)
       when is_atom(module) and module in @built_in_recognizers do
    opts = built_in_recognizer_options(options, recognizer_opts)

    run_builtin_recognizer(
      module,
      text,
      opts,
      callback_backed_builtin?(module, opts)
    )
  end

  defp run_recognizer({module, recognizer_opts}, text, options) when is_atom(module) do
    run_module_recognizer(
      module,
      text,
      Options.to_keyword(options) |> Keyword.merge(recognizer_opts)
    )
  end

  defp run_recognizer(module, text, options)
       when is_atom(module) and module in @built_in_recognizers do
    run_builtin_recognizer(
      module,
      text,
      Options.to_keyword(options),
      callback_backed_builtin?(module, options)
    )
  end

  defp run_recognizer(module, text, options) when is_atom(module) do
    run_module_recognizer(module, text, Options.to_keyword(options))
  end

  defp run_builtin_recognizer(module, text, opts, callback_backed?, records \\ nil) do
    result =
      if records,
        do: module.analyze_with_records(text, opts, records),
        else: module.analyze(text, opts)

    case result do
      {:ok, results} ->
        validate_builtin_results(results, text, module, callback_backed?)

      {:error, reason} ->
        {:error, {:recognizer_failed, recognizer_name(module), safe_callback_reason(reason)}}

      results when is_list(results) ->
        validate_builtin_results(results, text, module, callback_backed?)

      _invalid ->
        callback_result_error(module)
    end
  rescue
    _error -> {:error, {:recognizer_failed, recognizer_name(module), :exception}}
  catch
    :throw, _reason -> {:error, {:recognizer_failed, recognizer_name(module), :throw}}
    :exit, _reason -> {:error, {:recognizer_failed, recognizer_name(module), :exit}}
  end

  defp run_module_recognizer(module, text, opts) do
    case module.analyze(text, opts) do
      {:ok, results} ->
        validate_callback_results(results, text, module)

      {:error, reason} ->
        {:error, {:recognizer_failed, recognizer_name(module), safe_callback_reason(reason)}}

      results when is_list(results) ->
        validate_callback_results(results, text, module)

      _invalid ->
        callback_result_error(module)
    end
  rescue
    _error -> {:error, {:recognizer_failed, recognizer_name(module), :exception}}
  catch
    :throw, _reason -> {:error, {:recognizer_failed, recognizer_name(module), :throw}}
    :exit, _reason -> {:error, {:recognizer_failed, recognizer_name(module), :exit}}
  end

  defp validate_builtin_results(results, text, module, callback_backed?) do
    if callback_backed? do
      validate_callback_results(results, text, module)
    else
      validate_trusted_builtin_results(results, text, module)
    end
  end

  defp validate_trusted_builtin_results(results, text, module) do
    if is_list(results) and not List.improper?(results) and
         Enum.all?(results, &valid_builtin_result?(&1, text)) do
      {:ok, results}
    else
      callback_result_error(module)
    end
  end

  defp callback_backed_builtin?(Obscura.Recognizer.Phone, %Options{} = options) do
    options.phone_parser not in [nil, :hybrid] or not is_nil(options.phone_validator)
  end

  defp callback_backed_builtin?(Obscura.Recognizer.Phone, opts) when is_list(opts) do
    Keyword.get(opts, :phone_parser) not in [nil, :hybrid] or
      not is_nil(Keyword.get(opts, :phone_validator))
  end

  defp callback_backed_builtin?(_module, _opts), do: false

  defp valid_builtin_result?(%Result{} = result, text) do
    CoverageSpan.valid?(result.coverage, text) and
      valid_result_identity?(result) and
      result.start == result.byte_start and result.end == result.byte_end and
      (is_nil(result.text) or is_binary(result.text)) and is_map(result.metadata) and
      Offset.validate_span(text, %{
        byte_start: result.byte_start,
        byte_end: result.byte_end,
        value: result.text
      }) == :ok
  end

  defp valid_builtin_result?(_result, _text), do: false

  defp run_many_recognizers(
         recognizers,
         texts,
         %{parallel_recognizers: true} = options,
         artifacts_by_text
       ) do
    initial = List.duplicate([], length(texts))

    recognizers
    |> Task.async_stream(&run_many_recognizer(&1, texts, options, artifacts_by_text),
      max_concurrency: max(length(recognizers), 1),
      on_timeout: :kill_task,
      ordered: true,
      timeout: options.recognizer_timeout
    )
    |> Enum.reduce_while({:ok, initial}, fn
      {:ok, {:ok, results_by_text}}, {:ok, acc} ->
        {:cont, {:ok, merge_by_text(acc, results_by_text)}}

      {:ok, {:error, reason}}, {:ok, _acc} ->
        {:halt, {:error, reason}}

      {:exit, _reason}, {:ok, _acc} ->
        {:halt, {:error, {:recognizer_failed, :parallel, :exit}}}
    end)
  end

  defp run_many_recognizers(recognizers, texts, options, artifacts_by_text) do
    initial = List.duplicate([], length(texts))

    Enum.reduce_while(recognizers, {:ok, initial}, fn recognizer, {:ok, acc} ->
      case run_many_recognizer(recognizer, texts, options, artifacts_by_text) do
        {:ok, results_by_text} -> {:cont, {:ok, merge_by_text(acc, results_by_text)}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp run_many_recognizer({:postal, module, records}, texts, options, artifacts_by_text) do
    Enum.zip([texts, artifacts_by_text, records])
    |> collect_many(fn {text, artifacts, row} ->
      run_recognizer({:postal, module, row}, text, %{options | nlp_artifacts: artifacts})
    end)
  end

  defp run_many_recognizer({module, recognizer_opts}, texts, options, artifacts_by_text)
       when is_atom(module) do
    opts =
      if module in @built_in_recognizers do
        built_in_recognizer_options(options, recognizer_opts)
      else
        Options.to_keyword(options) |> Keyword.merge(recognizer_opts)
      end

    cond do
      central_artifacts?(options) ->
        run_many_fallback({module, recognizer_opts}, texts, options, artifacts_by_text)

      function_exported?(module, :analyze_many, 2) ->
        normalize_many_result(module.analyze_many(texts, opts), module, texts)

      true ->
        run_many_fallback({module, recognizer_opts}, texts, options, artifacts_by_text)
    end
  rescue
    _error -> {:error, {:recognizer_failed, recognizer_name(module), :exception}}
  catch
    :throw, _reason -> {:error, {:recognizer_failed, recognizer_name(module), :throw}}
    :exit, _reason -> {:error, {:recognizer_failed, recognizer_name(module), :exit}}
  end

  defp run_many_recognizer(module, texts, options, artifacts_by_text) when is_atom(module) do
    opts = Options.to_keyword(options)

    cond do
      central_artifacts?(options) ->
        run_many_fallback(module, texts, options, artifacts_by_text)

      function_exported?(module, :analyze_many, 2) ->
        normalize_many_result(module.analyze_many(texts, opts), module, texts)

      true ->
        run_many_fallback(module, texts, options, artifacts_by_text)
    end
  rescue
    _error -> {:error, {:recognizer_failed, recognizer_name(module), :exception}}
  catch
    :throw, _reason -> {:error, {:recognizer_failed, recognizer_name(module), :throw}}
    :exit, _reason -> {:error, {:recognizer_failed, recognizer_name(module), :exit}}
  end

  defp run_many_recognizer(recognizer, texts, options, artifacts_by_text) do
    run_many_fallback(recognizer, texts, options, artifacts_by_text)
  end

  defp central_artifacts?(options) do
    not is_nil(options.nlp_engine) or is_list(options.nlp_artifacts)
  end

  defp built_in_recognizer_options(options, recognizer_opts) do
    options
    |> Options.to_keyword()
    |> Keyword.merge(recognizer_opts)
    |> Keyword.put(:include_text, options.include_text)
    |> Keyword.put(:allow_list, options.allow_list)
  end

  defp run_many_fallback(recognizer, texts, options, artifacts_by_text) do
    texts
    |> Enum.zip(artifacts_by_text)
    |> collect_many(fn {text, artifacts} ->
      run_recognizer(recognizer, text, %{options | nlp_artifacts: artifacts})
    end)
  end

  defp collect_many(rows, run) do
    rows
    |> Enum.reduce_while({:ok, []}, fn row, {:ok, acc} ->
      case run.(row) do
        {:ok, results} -> {:cont, {:ok, [results | acc]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, results} -> {:ok, Enum.reverse(results)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp normalize_many_result({:ok, results}, module, texts),
    do: validate_many_callback_results(results, texts, module)

  defp normalize_many_result({:error, reason}, module, _texts),
    do: {:error, {:recognizer_failed, recognizer_name(module), safe_callback_reason(reason)}}

  defp normalize_many_result(results, module, texts) when is_list(results),
    do: validate_many_callback_results(results, texts, module)

  defp normalize_many_result(_invalid, module, _texts), do: callback_result_error(module)

  defp merge_by_text(left, right) do
    Enum.zip_with(left, right, &Kernel.++/2)
  end

  defp post_process(results, text, options) do
    filtered =
      results
      |> Fields.isolate_person_fields(text, options)
      |> filter_and_enhance(text, options)
      |> Fields.mark_mixed(text)

    resolved =
      StageDiagnostics.measure(:conflict_resolution, fn ->
        filtered |> Fields.normalize(text) |> Conflict.resolve(options.conflict_strategy)
      end)

    StageDiagnostics.measure(:final_assembly, fn ->
      resolved
      |> CoverageSpan.retain(filtered)
      |> Enum.sort_by(&{&1.start, &1.end, &1.entity})
      |> ResultText.finalize(text, options.include_text)
    end)
  end

  defp filter_and_enhance(results, text, options) do
    if StageDiagnostics.enabled?() do
      filter_and_enhance_with_diagnostics(results, text, options)
    else
      results
      |> filter_requested_entities(options.entities)
      |> AllowList.filter(options.allow_list, text)
      |> Context.enhance(text, options)
      |> filter_accepted(options)
    end
  end

  defp filter_and_enhance_with_diagnostics(results, text, options) do
    candidates =
      StageDiagnostics.measure(:analyzer_filtering, fn ->
        results
        |> filter_requested_entities(options.entities)
        |> AllowList.filter(options.allow_list, text)
      end)

    enhanced =
      StageDiagnostics.measure(:context_enhancement, fn ->
        Context.enhance(candidates, text, options)
      end)

    StageDiagnostics.measure(:acceptance_filtering, fn ->
      filter_accepted(enhanced, options)
    end)
  end

  defp filter_accepted(results, options) do
    Enum.filter(results, &(Context.accepted?(&1) and &1.score >= options.score_threshold))
  end

  defp filter_requested_entities(results, entities) do
    Enum.filter(results, &(&1.entity in entities))
  end

  defp artifacts_for_text(text, options) do
    if dependency_light_artifacts_can_be_deferred?(options) do
      {:ok, nil}
    else
      StageDiagnostics.measure(:nlp_artifacts, fn ->
        NLPEngine.build_artifacts(text, Options.to_keyword(options))
      end)
    end
  end

  defp artifacts_for_many(texts, options) do
    if dependency_light_artifacts_can_be_deferred?(options) do
      {:ok, List.duplicate(nil, length(texts))}
    else
      NLPEngine.build_many(texts, Options.to_keyword(options))
    end
  end

  defp dependency_light_artifacts_can_be_deferred?(options) do
    options.profile == :deterministic_plus and options.recognizers == [] and
      is_nil(options.nlp_artifacts) and is_nil(options.nlp_engine)
  end

  defp telemetry_metadata(options, status, result_count) do
    %{
      profile: options.profile,
      requested_profile: options.requested_profile,
      entities: options.entities,
      result_count: result_count,
      status: status,
      input_type: :string
    }
  end

  defp elapsed_native(start), do: System.monotonic_time() - start

  defp maybe_detect_language(_text, %{detect_language: false} = options), do: {:ok, options}

  defp maybe_detect_language(text, %{language_detector: detector} = options)
       when is_atom(detector) and not is_nil(detector) do
    case detector.detect(text, Options.to_keyword(options)) do
      {:ok, language} ->
        with {:ok, language} <- Obscura.Language.normalize(language) do
          {:ok, %{options | language: language}}
        end

      {:error, reason} ->
        {:error, {:language_detection_failed, safe_callback_reason(reason)}}
    end
  end

  defp maybe_detect_language(_text, _options), do: {:error, :missing_language_detector}

  defp recognizer_name(module) when is_atom(module) do
    if function_exported?(module, :name, 0) do
      case module.name() do
        name when is_atom(name) and not is_nil(name) -> name
        _invalid -> module
      end
    else
      module
    end
  rescue
    _error -> module
  catch
    _kind, _reason -> module
  end

  defp pattern_definition_name(%PatternDefinition{name: name})
       when is_atom(name) and not is_nil(name),
       do: name

  defp pattern_definition_name(%PatternDefinition{}), do: :pattern_definition

  defp validate_callback_results(results, text, module) when is_list(results) do
    if not List.improper?(results) and Enum.all?(results, &valid_result?(&1, text)) do
      {:ok, results}
    else
      callback_result_error(module)
    end
  end

  defp validate_callback_results(_results, _text, module), do: callback_result_error(module)

  defp validate_many_callback_results(results, texts, module)
       when is_list(results) and is_list(texts) do
    valid? =
      not List.improper?(results) and length(results) == length(texts) and
        Enum.zip(results, texts)
        |> Enum.all?(fn {row, text} ->
          match?({:ok, _results}, validate_callback_results(row, text, module))
        end)

    if valid?, do: {:ok, results}, else: callback_result_error(module)
  end

  defp validate_many_callback_results(_results, _texts, module),
    do: callback_result_error(module)

  defp valid_result?(%Result{} = result, text) do
    CoverageSpan.valid?(result.coverage, text) and
      valid_result_identity?(result) and
      valid_result_offsets?(result, text) and
      valid_result_payload?(result) and
      valid_explanation?(result.explanation, text) and
      valid_result_metadata?(result.metadata, text)
  end

  defp valid_result?(_result, _text), do: false

  defp valid_result_identity?(result) do
    is_atom(result.entity) and not is_nil(result.entity) and is_number(result.score) and
      (is_nil(result.recognizer) or is_atom(result.recognizer))
  end

  defp valid_result_offsets?(result, text) do
    result.start == result.byte_start and result.end == result.byte_end and
      Offset.validate_span(text, %{
        byte_start: result.byte_start,
        byte_end: result.byte_end,
        value: result.text
      }) == :ok
  end

  defp valid_result_payload?(result) do
    (is_nil(result.text) or is_binary(result.text)) and
      (is_nil(result.source_entity) or is_binary(result.source_entity))
  end

  defp valid_explanation?(nil, _text), do: true

  defp valid_explanation?(%Explanation{} = explanation, text) do
    valid_explanation_identity?(explanation) and
      valid_explanation_scores?(explanation) and
      valid_explanation_context?(explanation) and
      valid_callback_metadata?(explanation.metadata, text)
  end

  defp valid_explanation?(_explanation, _text), do: false

  defp valid_explanation_identity?(explanation) do
    is_atom(explanation.recognizer) and not is_nil(explanation.recognizer) and
      is_atom(explanation.pattern) and not is_nil(explanation.pattern) and
      (is_nil(explanation.validation) or is_atom(explanation.validation))
  end

  defp valid_explanation_scores?(explanation) do
    is_number(explanation.score) and
      (is_nil(explanation.original_score) or is_number(explanation.original_score)) and
      is_number(explanation.score_context_delta)
  end

  defp valid_explanation_context?(explanation) do
    is_list(explanation.context_words) and not List.improper?(explanation.context_words) and
      Enum.all?(explanation.context_words, &is_binary/1)
  end

  defp valid_callback_metadata?(metadata, text) do
    is_map(metadata) and ResultText.safe_callback_term?(metadata, text)
  end

  defp valid_result_metadata?(metadata, text) do
    valid_callback_metadata?(metadata, text) and
      valid_context_metadata?(metadata)
  end

  defp valid_context_metadata?(metadata) do
    valid_metadata_keys?(metadata, @context_word_metadata_keys, &valid_context_words?/1) and
      valid_metadata_keys?(metadata, @context_boolean_metadata_keys, &is_boolean/1) and
      valid_metadata_keys?(metadata, @context_number_metadata_keys, &valid_context_number?/1)
  end

  defp valid_metadata_keys?(metadata, keys, validator) do
    Enum.all?(keys, fn key ->
      case Map.fetch(metadata, key) do
        {:ok, value} -> validator.(value)
        :error -> true
      end
    end)
  end

  defp valid_context_words?(words) do
    is_list(words) and not List.improper?(words) and
      Enum.all?(words, &(is_binary(&1) or is_atom(&1) or is_number(&1)))
  end

  defp valid_context_number?(value), do: is_number(value) and value >= 0

  defp callback_result_error(module) do
    {:error, {:recognizer_failed, recognizer_name(module), :invalid_callback_result}}
  end

  defp safe_callback_reason(reason) when is_atom(reason), do: reason

  defp safe_callback_reason({code, detail}) when is_atom(code) and is_atom(detail),
    do: {code, detail}

  defp safe_callback_reason(_reason), do: :callback_error
end
