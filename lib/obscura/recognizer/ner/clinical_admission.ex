defmodule Obscura.Recognizer.NER.ClinicalAdmission do
  @moduledoc false

  alias Obscura.AllowList

  # A named care provider in a statement of inpatient admission is acting
  # as an institution. A visit, a nearby place or a name alone is ambiguous.
  # The prefix is byte-bounded and can start inside a UTF-8 character.
  @admission ~r"""
  (?:\A|[\s(])(
    (?i:
      (?:was|were)\h{1,4}(?:admitted\h{1,4}to|hospitali[sz]ed\h{1,4}at)(?:\h{1,4}the)?
      |foi\h{1,4}internad[oa]\h{1,4}n[oa]
      |fue\h{1,4}(?:ingresad[oa]|hospitalizad[oa])\h{1,4}en(?:\h{1,4}(?:el|la))?
    )\h{1,4}
  )\z
  """x
  @word ~S"\p{Lu}[\p{L}\p{M}’'-]{0,39}"
  @name "#{@word}(?:\\h{1,4}(?:(?:de|da|do|del|das|dos)\\h{1,4})?#{@word}){0,4}"
  @kind ~S"(?:Hospital|Clinic|Clínica|Medical\h{1,4}Cent(?:er|re))"
  @provider ~r/\A(?:#{@kind}\h{1,4}#{@name}|#{@name}\h{1,4}#{@kind})\z/u
  @unrelated ~r/\b(?:Road|Street|Avenue|Lane|Drive|Park|Holdings|University|Bank|School|Phone|Email|Contact|PIN|ID|SSN|DOB)\b/iu
  @end_name ~r/\G(?:\z|\R|[,;!?)]|\.(?=\s|\z)|\h{1,4}(?:\p{Ll}|\z|\R|[.,;!?)]))/u

  # The Accurate cascade can propose a location nested in a provider.
  # Keep the primary organization evidence even for location-only requests
  # until the cascade has decided which bytes a location operator may read.
  def primary_options(primary, opts) do
    if is_list(primary[:entities]) and :organization not in primary[:entities] and enabled?(opts) do
      Keyword.update!(primary, :entities, &[:organization | &1])
    else
      primary
    end
  end

  def classify(results, text, opts) do
    if enabled?(opts) do
      Enum.map(results, &classify_one(&1, text, opts))
    else
      results
    end
  end

  defp enabled?(opts) do
    opts[:profile] in [:hybrid_ner_tner_conservative, :hybrid_ner_tner_jean_location_cascade] and
      opts[:context_match] == :whole_word and opts[:context_boost] != 0.0 and
      not custom_policy?(opts[:context_policies])
  end

  defp custom_policy?(policies) when policies in [nil, %{}, []], do: false

  defp custom_policy?(policies) do
    keys = [:ner, :organization, :location, {:ner, :location}, {:ner, :organization}]
    Enum.any?(policies, fn {key, _} -> key in keys end)
  end

  # Keep the secondary replacement obligation, including any bytes beyond
  # the provider, without giving a second reader access to its name.
  def finalize_cascade(results, text, opts) do
    if enabled?(opts) do
      entities = Keyword.get(opts, :entities, [:person, :organization, :location])

      results
      |> Enum.map(&classify_one(&1, text, opts))
      |> isolate_secondary()
      |> Enum.filter(&(&1.entity in entities))
    else
      results
    end
  end

  defp isolate_secondary(results) do
    providers = Enum.filter(results, &(&1.metadata[:context_source] == :clinical_admission))

    if providers == [] do
      results
    else
      Enum.map(results, &isolate(&1, providers))
    end
  end

  defp isolate(%{entity: :location, metadata: %{cascade_role: :secondary}} = result, providers) do
    if Enum.any?(providers, &Obscura.Conflict.overlaps?(&1, result)),
      do: put_in(result.metadata[:mixed_field], true),
      else: result
  end

  defp isolate(result, _), do: result

  defp classify_one(%{metadata: %{cascade_role: :secondary}} = result, _, _), do: result

  defp classify_one(
         %{
           entity: entity,
           metadata: %{model_label: label} = meta,
           byte_start: first,
           byte_end: last
         } = result,
         text,
         opts
       )
       when (entity == :organization and label == "ORG") or
              (entity == :location and label == "FAC" and meta.requires_context == true) do
    left = max(0, first - 64)
    prefix = binary_part(text, left, first - left)
    value = binary_part(text, first, last - first)

    with [_, cue] <- Regex.run(@admission, prefix),
         true <- length(String.split(cue)) <= opts[:context_prefix_count],
         true <- Regex.match?(@provider, value),
         false <- Regex.match?(@unrelated, value),
         [_] <- Regex.run(@end_name, text, offset: last, return: :index),
         true <-
           entity == :organization or AllowList.filter([result], opts[:allow_list], text) != [] do
      metadata =
        Map.merge(meta, %{
          context_words: [],
          context_matched: true,
          context_source: :clinical_admission
        })

      %{result | entity: :organization, metadata: metadata}
    else
      _ -> result
    end
  end

  defp classify_one(result, _, _), do: result
end
