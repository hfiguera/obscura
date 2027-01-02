# Balanced and Accurate

Use `:balanced` to find people, locations and organizations in prose.
Choose `:accurate` if you can afford a second model to recover missed
locations. It prepares both models up front and calls the second only
when you request locations and the first finds no accepted location.

Both use `tner/roberta-large-ontonotes5`. Review the
[model terms](model-asset-licensing.md) before downloading. Commercial
use requires LDC for-profit membership. If you need English names and
locations on CPU, consider [Efficient](efficient.md).

## Choose dependencies

Add Nx, Bumblebee and one backend to your application's dependencies.
Match them to the **Obscura version you installed**.

| Obscura | Nx | Bumblebee | Emily (Apple Silicon) | EXLA |
| --- | --- | --- | --- | --- |
| 0.2.0 | 0.13.1 | 0.7.1 | 0.7.2 | 0.12.0 |
| 0.3.0 through 0.5.4 | 1.1.x | 0.8.x | 1.4.x | 1.1.x |

For example, on Apple Silicon with Obscura 0.5.4, add these entries
alongside the [base dependency](../README.md#installation).

```elixir
[
  {:nx, "~> 1.1.0"},
  {:bumblebee, "~> 0.8.0"},
  {:emily, "~> 1.4.0"}
]
```

Run `mix deps.get` and restart IEx. On other platforms, replace Emily with
the matching EXLA dependency and use `real_model_backend: :exla` below.
Omit `emily_fallback` with EXLA. Check the actual device before relying on
GPU performance.

To try [experimental EMLX](optional-dependencies-and-assets.md#experimental-emlx-on-apple-silicon)
on Apple Silicon, replace the Emily dependency with `{:emlx, "~> 0.6.0"}`,
select `real_model_backend: :emlx` and omit `emily_fallback`. Use one backend
per VM because preparation changes global Nx defaults.

## Prepare once

Use synthetic text for the first run. This example allows a download.
Once the cache is populated, replace `allow_download: true` with
`offline: true`. Setting both keeps the runtime offline.

```elixir
{:ok, runtime} =
  Obscura.Profile.prepare(:balanced,
    real_model_backend: :emily,
    emily_fallback: :raise,
    allow_download: true,
    compile: [batch_size: 1, sequence_length: 128]
  )

{:ok, result} = Obscura.redact("Rachel works at Google in Paris.", profile: runtime)
result.text
#=> "[REDACTED] works at [REDACTED] in [REDACTED]."
```

Model predictions can vary. To use Accurate, change the first argument of `prepare/2` to `:accurate`.
Keep passing the returned runtime to `analyze/2` or `redact/2`. Passing
a model name alone won't start a model or download assets.

For an interactive cache setup with progress, run
`mix obscura.profile.prepare --profile balanced --backend emily --allow-download`.
A separate Mix process can populate the cache, but your application still
needs its own runtime. See [troubleshooting](runtime-diagnostics.md) for
missing files, unsupported devices and timeouts.

## Supervise the runtime

After provisioning the cache, put this child in your application's
supervision tree. A single preparer lets callers share the loaded model.

```elixir
{Obscura.Profile.Preparer,
 name: MyApp.ObscuraRuntime,
 profile: :balanced,
 prepare_options: [offline: true, real_model_backend: :emily, emily_fallback: :raise]}
```

Check readiness at startup before accepting requests.

```elixir
case Obscura.Profile.Preparer.await(MyApp.ObscuraRuntime, :timer.minutes(30)) do
  {:ok, runtime} -> {:ok, runtime}
  {:error, diagnostic} -> {:error, diagnostic.code}
end
```

Use `Obscura.Profile.Preparer.runtime/1` to retrieve the prepared runtime.
If preparation fails, check `Obscura.Profile.Preparer.status/1` for the
diagnostic before retrying. See the [asset reference](optional-dependencies-and-assets.md)
for cache locations and download controls.
