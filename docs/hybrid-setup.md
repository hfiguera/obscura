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

| Obscura | Nx | Bumblebee | Apple Silicon backend | EXLA |
| --- | --- | --- | --- | --- |
| 0.2.0 | 0.13.1 | 0.7.1 | Emily 0.7.2 | 0.12.0 |
| 0.3.0 through 0.5.4 | 1.1.x | 0.8.x | Emily 1.4.x | 1.1.x |
| Unreleased | 1.1.x | 0.8.x | EMLX 0.6.x | 1.1.x |

For the unreleased Apple Silicon setup, add these entries
alongside the base dependency.

```elixir
[
  {:nx, "~> 1.1.0"},
  {:bumblebee, "~> 0.8.0"},
  {:emlx, "~> 0.6.0"}
]
```

Run `mix deps.get` and restart IEx. Read the [experimental EMLX setup](optional-dependencies-and-assets.md#experimental-emlx-on-apple-silicon)
for macOS requirements and memory settings. Use one backend per VM because
preparation changes global Nx defaults. On other platforms use the matching
EXLA dependency and `real_model_backend: :exla`. Verify device placement.

## Prepare once

Use synthetic text for the first run. This example allows a download.
Once the cache is populated, replace `allow_download: true` with
`offline: true`. Setting both keeps the runtime offline.

```elixir
{:ok, runtime} =
  Obscura.Profile.prepare(:balanced,
    real_model_backend: :emlx,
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
`mix obscura.profile.prepare --profile balanced --backend emlx --allow-download`.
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
 prepare_options: [offline: true, real_model_backend: :emlx]}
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
