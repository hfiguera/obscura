defmodule Obscura.Eval.Profile do
  @moduledoc """
  Profile support and unsupported-entity reporting for evaluation runs.
  """

  alias Obscura.Internal.Entities

  @doc """
  Returns the supported entities for an evaluation profile.
  """
  @spec supported_entities(atom()) :: [atom()]
  defdelegate supported_entities(profile), to: Entities, as: :supported

  @doc """
  Parses an evaluation profile from a CLI string.
  """
  @spec from_string(String.t()) :: {:ok, atom()} | {:error, term()}
  def from_string("fast"), do: {:ok, :fast}
  def from_string("balanced"), do: {:ok, :balanced}
  def from_string("accurate"), do: {:ok, :accurate}
  def from_string("openmed_pii"), do: {:ok, :openmed_pii}
  def from_string("spacy_cpu"), do: {:ok, :spacy_cpu}
  def from_string("efficient"), do: {:ok, :efficient}
  def from_string("context"), do: {:ok, :context}
  def from_string("llm_safe"), do: {:ok, :llm_safe}
  def from_string("deterministic_plus"), do: {:ok, :deterministic_plus}
  def from_string("nlp"), do: {:ok, :nlp}
  def from_string("hybrid_ner"), do: {:ok, :hybrid_ner}
  def from_string("hybrid_ner_conservative"), do: {:ok, :hybrid_ner_conservative}
  def from_string("hybrid_ner_balanced"), do: {:ok, :hybrid_ner_balanced}
  def from_string("hybrid_ner_org"), do: {:ok, :hybrid_ner_org}
  def from_string("hybrid_ner_org_high_recall"), do: {:ok, :hybrid_ner_org_high_recall}
  def from_string("hybrid_ner_dbmdz_conservative"), do: {:ok, :hybrid_ner_dbmdz_conservative}
  def from_string("hybrid_ner_tner_conservative"), do: {:ok, :hybrid_ner_tner_conservative}
  def from_string("hybrid_ner_tner_high_recall"), do: {:ok, :hybrid_ner_tner_high_recall}

  def from_string("hybrid_ner_tner_facebookai_org"),
    do: {:ok, :hybrid_ner_tner_facebookai_org}

  def from_string("hybrid_ner_tner_jean_location"),
    do: {:ok, :hybrid_ner_tner_jean_location}

  def from_string("hybrid_ner_tner_jean_location_gated"),
    do: {:ok, :hybrid_ner_tner_jean_location_gated}

  def from_string("hybrid_ner_tner_jean_location_cascade"),
    do: {:ok, :hybrid_ner_tner_jean_location_cascade}

  def from_string("hybrid_ner_bigmed_conservative"), do: {:ok, :hybrid_ner_bigmed_conservative}

  def from_string("ner_ortex_openmed_superclinical_small"),
    do: {:ok, :ner_ortex_openmed_superclinical_small}

  def from_string("hybrid_ner_ortex_openmed_superclinical_small"),
    do: {:ok, :hybrid_ner_ortex_openmed_superclinical_small}

  def from_string("ner_ortex_piiranha_v1"), do: {:ok, :ner_ortex_piiranha_v1}

  def from_string("hybrid_ner_ortex_piiranha_v1"),
    do: {:ok, :hybrid_ner_ortex_piiranha_v1}

  def from_string("gliner_ortex"), do: {:ok, :gliner_ortex}
  def from_string("hybrid_gliner_ortex"), do: {:ok, :hybrid_gliner_ortex}
  def from_string("hybrid_gliner_urchade"), do: {:ok, :hybrid_gliner_urchade}
  def from_string("hybrid_gliner_urchade_native"), do: {:ok, :hybrid_gliner_urchade_native}
  def from_string("privacy_filter_native"), do: {:ok, :privacy_filter_native}
  def from_string("hybrid_privacy_filter_native"), do: {:ok, :hybrid_privacy_filter_native}
  def from_string("phi"), do: {:ok, :phi}
  def from_string("real_ner"), do: {:ok, :real_ner}
  def from_string("real_pii"), do: {:ok, :real_pii}
  def from_string(profile), do: {:error, {:unknown_profile, profile}}

  @doc """
  Splits spans into supported and unsupported groups for a profile.
  """
  @spec split_spans([map()], atom()) :: %{supported: [map()], unsupported: [map()]}
  def split_spans(spans, profile) when is_list(spans) do
    supported = supported_entities(profile)

    Enum.reduce(spans, %{supported: [], unsupported: []}, fn span, acc ->
      entity = Map.fetch!(span, :entity)

      if entity in supported do
        %{acc | supported: [span | acc.supported]}
      else
        %{acc | unsupported: [span | acc.unsupported]}
      end
    end)
    |> then(fn acc ->
      %{supported: Enum.reverse(acc.supported), unsupported: Enum.reverse(acc.unsupported)}
    end)
  end
end
