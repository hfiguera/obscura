defmodule PersonCallbackCheck do
  @moduledoc false
  @behaviour Obscura.Operator.Custom

  @cases [
    {"My name is ", "Jordan Bank", "."},
    {"My name is ", "Ana María\nGarcía", "."},
    {"My name is ", "Maya Chen", " Order ID: AB123."},
    {"My name is ", "Maya Chen", " Next Appointment: Monday."},
    {"", "Lena", ", could I speak to your manager?"}
  ]

  @impl true
  def apply(value, %{entity: :person}, opts) do
    send(opts.pid, {opts.ref, value})
    {:ok, "[PERSON]"}
  end

  def run do
    for profile <- Obscura.Profile.names() do
      {:ok, runtime} = Obscura.Profile.prepare(profile, offline: true, emily_fallback: :raise)

      try do
        passed = Enum.count(@cases, &check(runtime, &1))
        IO.puts("#{profile} #{passed}/#{length(@cases)}")
      after
        if profile == :efficient, do: Obscura.Spacy.Serving.stop(runtime.resources.spacy)
      end
    end
  end

  defp check(runtime, {prefix, name, tail}) do
    ref = make_ref()
    op = %{type: :custom, module: __MODULE__, options: %{pid: self(), ref: ref}}
    opts = [profile: runtime, entities: [:person], operators: %{person: op}]
    {:ok, masked} = Obscura.redact(prefix <> name <> tail, opts)
    reads(ref) == [name] and masked.text == prefix <> "[PERSON]" <> tail
  end

  defp reads(ref) do
    receive do
      {^ref, value} -> [value | reads(ref)]
    after
      0 -> []
    end
  end
end

PersonCallbackCheck.run()
