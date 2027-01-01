Code.require_file("cases.exs", __DIR__)

defmodule BusinessIdentifierBenchmark do
  @moduledoc false
  alias Obscura.Eval.{BusinessIdentifiers, Metrics, RedactionCoverage}
  alias Obscura.Eval.Metrics.Statistics

  def run(mode, profile) do
    {:ok, runtime} = Obscura.Profile.prepare(profile, prepare_options(profile))
    opts = [profile: runtime] ++ BusinessIdentifiers.options(mode)
    samples = BusinessIdentifiers.samples()

    try do
      for _ <- 1..2, sample <- samples, do: redact(sample, opts)
      rows = Enum.map(samples, &measure(&1, opts))
      hits = sum_by(rows, & &1.hits)
      expected = sum_by(rows, & &1.expected)
      predicted = sum_by(rows, & &1.predicted)

      strict =
        Statistics.exact_metrics(%{
          true_positives: hits,
          support_count: expected,
          prediction_count: predicted
        }).strict

      times =
        for _ <- 1..10, sample <- samples do
          {us, _} = :timer.tc(fn -> redact(sample, opts) end)
          us / 1000
        end

      IO.inspect(%{
        profile: profile,
        mode: mode,
        samples: length(rows),
        expected: expected,
        strict: strict,
        wrong_type: sum_by(rows, & &1.wrong_type),
        fully_covered: sum_by(rows, & &1.coverage.total.fully_covered),
        extra_bytes: sum_by(rows, & &1.coverage.replaced_bytes_outside_annotations),
        altered_controls:
          Enum.count(rows, &(&1.expected == 0 and &1.coverage.replaced_bytes > 0)),
        latency_ms: Statistics.latency_summary(times)
      })
    after
      if runtime.resources[:spacy], do: Obscura.Spacy.Serving.stop(runtime.resources.spacy)
    end
  end

  defp sum_by(rows, fun), do: Enum.reduce(rows, 0, &(fun.(&1) + &2))

  defp prepare_options(profile) when profile in [:balanced, :accurate] do
    backend = if System.get_env("OBSCURA_REAL_MODEL_BACKEND") == "emily", do: :emily, else: :exla
    [offline: true, real_model_backend: backend, compile: [batch_size: 1, sequence_length: 128]]
  end

  defp prepare_options(_profile), do: [offline: true]

  defp redact(sample, opts) do
    {:ok, %{status: :ran} = result} = Obscura.redact(sample.text, opts)
    result
  end

  defp measure(sample, opts) do
    {:ok, found} = Obscura.analyze(sample.text, opts)

    score =
      Metrics.score(sample.spans, found, opts[:profile].profile,
        supported_entities: opts[:entities]
      )

    %{
      hits: score.strict.true_positives,
      expected: length(sample.spans),
      predicted: length(found),
      wrong_type: score.wrong_entity_type,
      coverage: RedactionCoverage.score(sample.spans, redact(sample, opts).items)
    }
  end
end

[mode, profile] = System.argv()

BusinessIdentifierBenchmark.run(
  Map.fetch!(%{"nearby" => :nearby, "label" => :label}, mode),
  Enum.find(Obscura.Profile.names(), &(Atom.to_string(&1) == profile)) || raise("unknown profile")
)
