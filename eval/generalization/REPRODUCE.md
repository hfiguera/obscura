# Reproduce the generalization audit

Use the [frozen protocol](PROTOCOL.md) and the [exact revisions](manifest.json).
The audit tree supplies the evaluation scripts. Run the two library revisions
in separate clean checkouts with their own locked dependencies. Use the
[same prerequisites as PR #51](../release_candidate/README.md#reproduce)
including Python 3.11 with PyArrow, the three development datasets, Redact
English, Gretel validation and test, and the offline spaCy and Emily assets.
Use Elixir 1.20.5 and OTP 29.2.1 in both trees. Prepare the tag with
`OBSCURA_COMPATIBILITY_RUNTIME=1`. Set `OBSCURA_SPACY_MODEL_DIR` to the
verified model directory. Do not send raw data or predictions to CI logs.

Set `tag` and `main` to the absolute checkout paths. Set `prior` to a private
directory containing `data.json`, `selection.json`, `main.json` and `prior.json`
from the [independent privacy protocol](../independent_privacy/README.md#reproduce).
Those last two files refer to that protocol's historical references.
Set `baseline` to the absolute path of the [generated privacy baseline at
9121378](../privacy_holdout/README.md). Start from the audit checkout.

## Prepare without scoring

```sh
set -e
umask 077
root=$PWD
audit=$root/eval/generalization
work=$(mktemp -d)
export MIX_ENV=test ERL_FLAGS="+S 6:6"
export OBSCURA_REAL_MODEL_BACKEND=emily OBSCURA_EMILY_FALLBACK=raise
base=https://huggingface.co/datasets/gretelai/gretel-pii-masking-en-v1
rev=e06eb1499ca8d54470f085021cd8e54f9efac7fd
curl -fsSL "$base/resolve/$rev/data/train-00000-of-00001.parquet" -o "$work/train.parquet"
mix run -e '
  alias Obscura.Eval.Operational.Dataset
  texts = for name <- Dataset.names(), {:ok, data} <- [Dataset.load(name)], row <- data.samples, do: row.text
  File.write!(hd(System.argv()), Jason.encode!(texts))
' "$work/dev.json"
python3 -B -m unittest discover -s eval/release_candidate
python3 -B -m unittest discover -s "$audit"
python3 -B "$audit/freeze.py" "$work/train.parquet" "$prior/data.json" \
  "$work/dev.json" "$prior/selection.json" "$work/sample.json"
```

The [selection code](freeze.py) reproduces the original sample for exclusion,
checks normalized overlap, and refuses to write if the combined digest
differs. The [paired templates](probes.py) are synthetic. They use the
default language setting even when a cue or format changes.

## Run

```sh
(cd "$main"
  env -u OBSCURA_SPACY_MODEL_DIR mix test --warnings-as-errors
  mix ci.base
  mix run eval/operator_privacy/run.exs --output "$work/ops.json"
  mix run eval/privacy_holdout/run.exs --seed 80391 --baseline "$baseline" --output "$work/hold.json"
  mix run eval/independent_privacy/run.exs check "$prior/selection.json" \
    "$prior/main.json" "$prior/prior.json" "$work/independent.json"
)
for phase in sample development timing; do
  bash "$audit/compare.sh" "$phase" "$tag" "$main" "$work/sample.json" "$work"
done
```

Run the [optional asset tests](../../docs/optional-dependencies-and-assets.md)
and `mix ci.real_model_smoke` on main. Check that the optional tests really
ran. Keep timing isolated from all other jobs. The sample phase checks
the input digest and Git revisions before inference. Only the development
phase loads newer diagnostic helpers into the tag, as in PR #51.

## Score

Run both commands even when the first reports failed checks. Exit status
1 with a complete JSON report denotes a failed check or a latency flag.
An exception, truncated JSON or missing result invalidates the run.
Review test status separately. Neither scorer alone can authorize release.

```sh
sample_status=0
controls_status=0
python3 -B "$audit/audit.py" "$work/sample.json" "$work/tag.json" "$work/main.json" \
  > "$work/results.json" || sample_status=$?
python3 -B "$audit/controls.py" "$work" > "$work/controls.json" || controls_status=$?
test "$sample_status" = 0 && test "$controls_status" = 0
```

Publish only the aggregate results and controls. In the paired counts,
a missing outcome key means zero. A partial replacement counts as a failure
for full coverage even if the prediction has the expected label. A different
entity can cover the entire value, so exact detection and full coverage can
disagree. Per-label losses can overlap. Use the union-based profile counts
when reporting total bytes.
