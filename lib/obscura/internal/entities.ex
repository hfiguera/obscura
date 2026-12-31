defmodule Obscura.Internal.Entities do
  @moduledoc false

  alias Obscura.Recognizer.PrivacyFilter.Native, as: PrivacyFilterNative

  # These lists are ordered. In particular the original identifier and NLP
  # profiles use declaration order, while the hybrid profiles use sorted lists.
  @identifiers ~w(email phone credit_card iban us_ssn ip_address domain url)a
  @nlp @identifiers ++ ~w(person organization location date_time nationality)a
  @deterministic_base Enum.sort(
                        @identifiers ++ ~w(date_time location person street_address title)a
                      )
  @deterministic_plus Enum.sort([:organization | @deterministic_base])
  @hybrid_ner Enum.sort(@identifiers ++ ~w(person location organization)a)
  @hybrid_with_addresses Enum.sort(@hybrid_ner ++ [:date_time, :street_address])

  @hybrid_ner_profiles [
    :hybrid_ner,
    :hybrid_ner_conservative,
    :hybrid_ner_balanced,
    :hybrid_ner_org,
    :hybrid_ner_org_high_recall,
    :hybrid_ner_dbmdz_conservative,
    :hybrid_ner_tner_high_recall,
    :hybrid_ner_tner_facebookai_org,
    :hybrid_ner_tner_jean_location,
    :hybrid_ner_tner_jean_location_gated,
    :hybrid_ner_bigmed_conservative,
    :gliner_ortex
  ]

  @spec identifiers() :: [atom()]
  def identifiers, do: @identifiers

  @spec deterministic_base() :: [atom()]
  def deterministic_base, do: @deterministic_base

  # The analyzer receives a resolved implementation profile. Historically these
  # model profiles opt into their broader label sets via explicit entity lists.
  @spec analyzer_defaults(atom()) :: [atom()]
  def analyzer_defaults(profile)
      when profile in [
             :real_ner,
             :ner_ortex_openmed_superclinical_small,
             :gliner_ortex,
             :privacy_filter_native,
             :hybrid_privacy_filter_native
           ],
      do: @identifiers

  def analyzer_defaults(profile), do: supported(profile)

  @spec supported(atom()) :: [atom()]
  def supported(profile) when profile in [:context, :llm_safe, :real_pii], do: @identifiers
  def supported(:nlp), do: @nlp
  def supported(:phi), do: @nlp ++ [:medical_condition, :medication, :patient_id, :provider]
  def supported(:real_ner), do: [:person, :organization, :location]
  def supported(profile) when profile in @hybrid_ner_profiles, do: @hybrid_ner

  def supported(profile)
      when profile in [
             :fast,
             :efficient,
             :balanced,
             :accurate,
             :deterministic_plus,
             :hybrid_ner_tner_conservative,
             :hybrid_ner_tner_jean_location_cascade
           ],
      do: @deterministic_plus

  def supported(profile) when profile in [:spacy_cpu, :hybrid_ner_ortex_piiranha_v1],
    do: @deterministic_base

  def supported(profile)
      when profile in [
             :hybrid_gliner_ortex,
             :hybrid_gliner_urchade,
             :hybrid_gliner_urchade_native
           ],
      do: @hybrid_with_addresses

  def supported(:ner_ortex_openmed_superclinical_small),
    do: ~w(credit_card date_time email ip_address location organization patient_id
           person phone url us_ssn)a

  def supported(:hybrid_ner_ortex_openmed_superclinical_small),
    do: Enum.sort([:patient_id | @hybrid_with_addresses])

  def supported(:ner_ortex_piiranha_v1),
    do: ~w(credit_card date_time email id location password person phone street_address
           us_driver_license us_ssn username zip_code)a

  def supported(profile) when profile in [:openmed_pii, :privacy_filter_native],
    do: PrivacyFilterNative.supported_entities()

  def supported(:hybrid_privacy_filter_native) do
    (@deterministic_plus ++ PrivacyFilterNative.supported_entities())
    |> Enum.uniq()
    |> Enum.sort()
  end

  def supported(_profile), do: []
end
