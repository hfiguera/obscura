Code.require_file("../release_candidate/sample.exs", __DIR__)

[version, input, output] = System.argv()
manifest = __DIR__ |> Path.join("manifest.json") |> File.read!() |> Jason.decode!()
{sha, 0} = System.cmd("git", ["rev-parse", "HEAD"])
true = String.trim(sha) == Map.fetch!(manifest["revisions"], version)
{_, 0} = System.cmd("git", ~w(diff --quiet HEAD -- lib mix.exs mix.lock))
ReleaseSample.run([input, output], manifest["sample"])
