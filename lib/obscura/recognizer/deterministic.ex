defmodule Obscura.Recognizer.Deterministic do
  @moduledoc false

  # Use the resolved profile so live calls and the compatibility evaluator
  # select the same rules. Model routing remains independent of this policy.
  @extended [:person, :organization, :location, :phone, :street_address, :date_time, :title]
  @rules %{
    deterministic_plus: @extended,
    hybrid_ner_tner_conservative: @extended,
    hybrid_ner_tner_jean_location_cascade: @extended,
    hybrid_gliner_ortex: [:street_address, :date_time],
    hybrid_gliner_urchade: [:street_address, :date_time],
    hybrid_gliner_urchade_native: [:street_address, :date_time]
  }

  @spec enabled?(keyword(), atom()) :: boolean()
  def enabled?(opts, :organization) do
    opts[:requested_profile] != :spacy_cpu and
      :organization in Map.get(@rules, opts[:profile], [])
  end

  def enabled?(opts, entity), do: entity in Map.get(@rules, opts[:profile], [])

  # Fast and Efficient share this implementation. Keep the historical
  # spaCy profile on its original rules, including in prepared runtimes.
  def extended_identifiers?(opts) do
    opts[:profile] == :deterministic_plus and opts[:requested_profile] != :spacy_cpu
  end
end
