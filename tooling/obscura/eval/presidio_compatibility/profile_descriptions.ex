defmodule Obscura.Eval.PresidioCompatibility.ProfileDescriptions do
  @moduledoc false

  def adapter_name(:nlp), do: "Obscura.Fixtures.ObscuraAnalyzerAdapter+FakeNERIntegration"

  def adapter_name(:deterministic_plus),
    do: "Obscura.Fixtures.ObscuraAnalyzerAdapter+DeterministicPlus"

  def adapter_name(:real_ner), do: "Obscura.Recognizer.NER.Serving"
  def adapter_name(:hybrid_ner), do: "Obscura.Deterministic+Obscura.Recognizer.NER.Serving"
  def adapter_name(:hybrid_ner_conservative), do: adapter_name(:hybrid_ner)

  def adapter_name(:hybrid_ner_balanced),
    do: "Obscura.Deterministic+Obscura.Recognizer.NER.Serving+BalancedORG"

  def adapter_name(:hybrid_ner_org),
    do: "Obscura.Deterministic+Obscura.Recognizer.NER.Serving+ORG"

  def adapter_name(:hybrid_ner_org_high_recall), do: adapter_name(:hybrid_ner_org)
  def adapter_name(:hybrid_ner_dbmdz_conservative), do: adapter_name(:hybrid_ner)
  def adapter_name(:hybrid_ner_tner_conservative), do: adapter_name(:hybrid_ner)
  def adapter_name(:hybrid_ner_tner_high_recall), do: adapter_name(:hybrid_ner)

  def adapter_name(:hybrid_ner_tner_facebookai_org),
    do: "Obscura.Deterministic+TNER.PersonLocation+FacebookAI.Organization"

  def adapter_name(:hybrid_ner_tner_jean_location),
    do: "Obscura.Deterministic+TNER.PersonOrganization+JeanBaptiste.Location"

  def adapter_name(:hybrid_ner_tner_jean_location_gated),
    do: "Obscura.Deterministic+TNER.PersonOrganization+GatedJeanBaptiste.Location"

  def adapter_name(:hybrid_ner_tner_jean_location_cascade),
    do: "Obscura.Deterministic+TNER.Primary+OutputAwareJeanBaptiste.Location"

  def adapter_name(:hybrid_ner_bigmed_conservative), do: adapter_name(:hybrid_ner)
  def adapter_name(:gliner_ortex), do: "Obscura.Recognizer.GLiNER.Ortex"

  def adapter_name(:hybrid_gliner_ortex),
    do: "Obscura.Deterministic+Obscura.Recognizer.GLiNER.Ortex"

  def adapter_name(:hybrid_gliner_urchade),
    do: "Obscura.Deterministic+Obscura.Recognizer.GLiNER.Ortex.Urchade"

  def adapter_name(:hybrid_gliner_urchade_native),
    do: "Obscura.Deterministic+Obscura.Recognizer.GLiNER.Native.Urchade"

  def adapter_name(:privacy_filter_native), do: "Obscura.Recognizer.PrivacyFilter.Native"

  def adapter_name(:hybrid_privacy_filter_native),
    do: "Obscura.Deterministic+Obscura.Recognizer.PrivacyFilter.Native"

  def adapter_name(_profile), do: "Obscura.Fixtures.ObscuraAnalyzerAdapter"

  def limitations(:nlp, scope) do
    [
      "Presidio-Research #{scope} compatibility report.",
      "The nlp profile uses deterministic fake NER outputs derived from gold spans; it is integration evidence only and must be excluded from accuracy comparison tables.",
      "Unsupported entities remain separate from analyzer failures."
    ]
  end

  def limitations(:real_ner, scope) do
    [
      "Presidio-Research #{scope} compatibility report using an explicitly opted-in real local model.",
      "Exact-span scoring is strict and may penalize tokenizer boundary differences.",
      "Only entities supported by the selected real model profile are scored as supported."
    ]
  end

  def limitations(:hybrid_ner, scope) do
    [
      "Presidio-Research #{scope} compatibility report using deterministic structured PII recognizers plus an explicitly opted-in real local NER model.",
      "Organization support is model-backed and thresholded because broad organization extraction is prone to false positives.",
      "Exact-span scoring is strict and IoU metrics should be reviewed for tokenizer boundary differences."
    ]
  end

  def limitations(:hybrid_ner_conservative, scope), do: limitations(:hybrid_ner, scope)

  def limitations(:hybrid_ner_balanced, scope) do
    [
      "Presidio-Research #{scope} compatibility report using deterministic structured PII recognizers plus an explicitly opted-in real local NER model.",
      "Organization support is enabled with a stricter threshold and context gating to balance recall against false positives.",
      "Exact-span scoring is strict and IoU metrics should be reviewed for tokenizer boundary differences."
    ]
  end

  def limitations(:hybrid_ner_org, scope) do
    [
      "Presidio-Research #{scope} compatibility report for Obscura hybrid deterministic plus real local NER with organization enabled.",
      "This profile is an explicit benchmark variant. The conservative :hybrid_ner profile still ignores organization labels by default because Presidio's default spaCy config treats ORG/ORGANIZATION as false-positive prone.",
      "Organization support is model-backed and thresholded because broad organization extraction is prone to false positives.",
      "Only entities supported by the selected real model profile are scored as supported."
    ]
  end

  def limitations(:hybrid_ner_org_high_recall, scope), do: limitations(:hybrid_ner_org, scope)

  def limitations(:hybrid_ner_dbmdz_conservative, scope) do
    [
      "Presidio-Research #{scope} compatibility report using deterministic recognizers plus dbmdz BERT-large with model-specific policy.",
      "Organization is allowed only behind higher threshold and context gating.",
      "The profile is intended to compare against V10 dbmdz without changing the library default."
    ]
  end

  def limitations(:hybrid_ner_tner_conservative, scope) do
    [
      "Presidio-Research #{scope} compatibility report using deterministic recognizers plus tner/roberta-large-ontonotes5 with conservative model-specific policy.",
      "The TNER model card reports strong OntoNotes5 results but warns that plain Transformers usage is not recommended because the CRF layer is unsupported; Bumblebee/Nx output must therefore be treated as experimental until measured.",
      "DATE/TIME and noisy non-PII OntoNotes labels are ignored by default; organization is allowed only behind higher threshold and context gating."
    ]
  end

  def limitations(:hybrid_ner_tner_high_recall, scope) do
    [
      "Presidio-Research #{scope} compatibility report using deterministic recognizers plus tner/roberta-large-ontonotes5 with an opt-in high-recall model policy.",
      "This profile deliberately lowers GPE/FAC/ORG thresholds only for benchmark tuning; conservative behavior is unchanged.",
      "Organization support remains model-backed and thresholded. No broad deterministic organization regex is enabled."
    ]
  end

  def limitations(:hybrid_ner_tner_facebookai_org, scope) do
    [
      "Presidio-Research #{scope} compatibility report using deterministic recognizers plus two explicitly opted-in local NER models.",
      "TNER handles person/location; FacebookAI XLM-R contributes organization spans only.",
      "This is an experimental multi-model contender profile and is not default behavior.",
      "The profile tests whether FacebookAI's organization recall gain can be preserved without its location false-positive cost."
    ]
  end

  def limitations(:hybrid_ner_tner_jean_location, scope) do
    [
      "Presidio-Research #{scope} compatibility report using deterministic recognizers plus two explicitly opted-in local NER models.",
      "TNER handles person/organization; Jean-Baptiste contributes location spans only with the strict LOC=0.995 train-selected policy.",
      "This is an experimental multi-model contender profile and is not default behavior.",
      "The profile tests whether each model's strongest entity can be combined without accepting Jean-Baptiste person/organization regressions."
    ]
  end

  def limitations(:hybrid_ner_tner_jean_location_gated, scope) do
    [
      "Presidio-Research #{scope} compatibility report using deterministic recognizers plus two explicitly opted-in local NER models.",
      "TNER handles person/organization; Jean-Baptiste contributes location spans only when a cheap location-context gate passes.",
      "This is an experimental latency profile and is not default behavior.",
      "The profile tests whether skipping the location-specialist model on low-signal texts reduces latency without losing the TNER plus Jean-Baptiste accuracy benefit."
    ]
  end

  def limitations(:hybrid_ner_tner_jean_location_cascade, scope) do
    [
      "Presidio-Research #{scope} compatibility report using deterministic recognizers and an output-aware two-model local NER cascade.",
      "TNER remains primary for person, organization, and location; Jean-Baptiste contributes only policy-selected location recovery spans.",
      "The cascade policy must be selected only on template_train and evaluated unchanged on heldout datasets.",
      "This profile is experimental and cannot replace :balanced unless fresh accuracy, latency, and reproducibility gates pass."
    ]
  end

  def limitations(:hybrid_ner_bigmed_conservative, scope) do
    [
      "Presidio-Research #{scope} compatibility report using deterministic recognizers plus BigMed/OpenMed with conservative model-specific policy.",
      "Noisy clinical/address/date source labels are ignored and structured model predictions are parser-validated before scoring.",
      "The profile tests whether BigMed's recall can be used without accepting the V11 false-positive rate."
    ]
  end

  def limitations(:gliner_ortex, scope) do
    [
      "Presidio-Research #{scope} compatibility report for the optional Obscura GLiNER Ortex adapter.",
      "This profile is GLiNER-only so it can be compared directly against the Python GLiNER hybrid_core reference report.",
      "The Elixir Tokenizers wrapper does not expose Python's is_split_into_words option; this adapter reconstructs the GLiNER words_mask from tokenizer byte offsets and reports that tokenization mode in metadata.",
      "The profile is opt-in and experimental. It is not a default recognizer path."
    ]
  end

  def limitations(:hybrid_gliner_ortex, scope) do
    [
      "Presidio-Research #{scope} compatibility report for deterministic structured PII plus optional GLiNER Ortex open-class recognition.",
      "GLiNER is restricted to person, location, and organization labels. Structured labels such as phone, credit card, IP address, domain, email, SSN, IBAN, and URL remain deterministic/parser-owned.",
      "The profile is opt-in and experimental. It does not change Obscura's conservative default behavior.",
      "Exact-span scoring is strict and IoU metrics should be reviewed for model boundary differences."
    ]
  end

  def limitations(:hybrid_gliner_urchade, scope) do
    [
      "Presidio-Research #{scope} compatibility report for deterministic structured PII plus the locally exported urchade/gliner_multi_pii-v1 model.",
      "GLiNER is restricted to person, location, and organization labels. Structured PII remains deterministic/parser-owned.",
      "The model repository does not publish ONNX or complete tokenizer assets; the pinned Obscura export procedure is required.",
      "This profile is opt-in and experimental until provenance, parity, accuracy, and operational promotion gates pass."
    ]
  end

  def limitations(:hybrid_gliner_urchade_native, scope) do
    [
      "Presidio-Research #{scope} compatibility report for deterministic structured PII plus the native Nx/Emily urchade/gliner_multi_pii-v1 model.",
      "GLiNER is restricted to person, location, and organization labels. Structured PII remains deterministic/parser-owned.",
      "The adapter requires the pinned local Safetensors and tokenizer export and forces both Emily fallback paths to raise.",
      "This profile is opt-in and experimental until parity, accuracy, latency, sustained-load, and memory gates pass."
    ]
  end

  def limitations(:deterministic_plus, scope) do
    [
      "Presidio-Research #{scope} compatibility report using deterministic local recognizers.",
      "Person and location recognizers are context-limited and are not broad NER replacements.",
      "Address recognition is limited to explicit generated Presidio-Research address contexts.",
      "Unsupported entities remain separate from analyzer failures."
    ]
  end

  def limitations(:privacy_filter_native, scope) do
    [
      "Presidio-Research #{scope} compatibility report for the optional native privacy-filter adapter.",
      "This profile uses privacy-filter alone so it can be compared directly against a Python privacy-filter reference run.",
      "The profile is opt-in and experimental. It is not a default recognizer path."
    ]
  end

  def limitations(:hybrid_privacy_filter_native, scope) do
    [
      "Presidio-Research #{scope} compatibility report for deterministic structured PII plus optional native privacy-filter recognition.",
      "This profile is intended to measure whether native privacy-filter improves broad PII recall without replacing deterministic structured recognizers.",
      "The profile is opt-in and experimental. Promotion requires heldout precision, recall, F1, F2, and latency evidence."
    ]
  end

  def limitations(_profile, scope) do
    [
      "Presidio-Research #{scope} compatibility report using deterministic Obscura recognizers.",
      "Presidio analyzer and anonymizer Python test cases are represented by converted fixtures, not executed in Python.",
      "Invalid gold samples from local Presidio-Research test data are dropped and counted in dataset.invalid_sample_count.",
      "Unsupported entities remain separate from analyzer false negatives."
    ]
  end
end
