# Account example and coverage study

The chart uses the chat results in `ten.json` and `nine.json` in the
[reproduction kit](coverage-study.zip). Both engines fully hid 2,050 of
2,868 labels in each run. The paired check in `difference.py` compares
individual characters and the IDs of pages with exposed text.
It also identifies page values that went from
fully hidden to entirely visible and checks those values in Obscura.

The opening figure uses the three outputs asserted in `example.py`.
We tried several invented strings and chose one that reproduced the
account issue. The Elixir test in `example.exs` uses the same input with
a prepared Efficient runtime. The tests check which entity the custom recognizer
returns on its own, the error with the prepared profile and the final
message after running the two passes separately. Both examples run
separately from the benchmark.
The archive contains no benchmark messages or documents.

## Updating the stills

Run these commands from the repository root with Playwright and Chromium
installed. The renderer uses each SVG’s final state for desktop, social
previews and phones.

```sh
python3 docs/blog/scenes/generate.py
node docs/blog/media/better-pii-detection-did-we-hide-more/render.cjs
```

## Data

[PrivacyBench+ by Tracer](https://huggingface.co/datasets/Tracer-ML/PrivacyBench-Plus/tree/4c52bbf08fd7816b629c01438d11c6be9a653287)
builds on [PrivacyBench by TonicAI](https://huggingface.co/datasets/TonicAI/Privacy-Bench).
We computed aggregate scores from the original annotations and model
outputs under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
