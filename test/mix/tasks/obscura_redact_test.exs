defmodule Mix.Tasks.ObscuraRedactTest do
  use ExUnit.Case, async: false

  setup do
    previous_shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)

    on_exit(fn ->
      Mix.shell(previous_shell)
    end)

    :ok
  end

  test "redact task writes file and refuses overwrite without force" do
    dir = tmp_dir!("redact")
    input = Path.join(dir, "input.txt")
    out = Path.join(dir, "redacted.txt")
    File.write!(input, "My name is Ana Lee. Email ana@example.com")

    Mix.Task.rerun("obscura.redact", [input, "--out", out])

    assert File.read!(out) == "My name is [REDACTED]. Email [EMAIL]"
    assert_receive {:mix_shell, :info, [_message]}

    assert_raise Mix.Error, fn ->
      Mix.Task.rerun("obscura.redact", [input, "--out", out])
    end
  end

  test "piping JSON to stdout exposes only replacement text and the two byte ranges" do
    input = "📧 ana@example.com"

    assert "" ==
             ExUnit.CaptureIO.capture_io(input, fn ->
               Mix.Task.rerun("obscura.redact", ["--stdin", "--stdout", "--format", "json"])
             end)

    assert_receive {:mix_shell, :info, [json]}
    refute json =~ "ana@example.com"
    assert %{"text" => "📧 [EMAIL]", "items" => [item]} = Jason.decode!(json)
    assert item["source_byte_start"] == byte_size("📧 ")
    assert item["source_byte_end"] == byte_size(input)
    assert item["replacement_byte_start"] == byte_size("📧 ")
    assert item["replacement_byte_end"] == byte_size("📧 [EMAIL]")
  end

  defp tmp_dir!(name) do
    dir =
      Path.join(
        System.tmp_dir!(),
        "obscura_phase5_cli_#{name}_#{System.unique_integer([:positive])}"
      )

    File.rm_rf!(dir)
    File.mkdir_p!(dir)
    dir
  end
end
