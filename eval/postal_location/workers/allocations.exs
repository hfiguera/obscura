# Mix prunes OTP tools from the application path. Load it for profiling only.
unless Code.ensure_loaded?(:tprof) do
  [tools] = Path.wildcard(Path.join(:code.root_dir(), "lib/tools-*/ebin"))
  true = Code.append_path(tools)
end

defmodule PostalAllocations do
  @moduledoc false

  alias Obscura.Recognizer.{Address, Location, Postal}

  def run do
    data = IO.read(:stdio, :eof) |> Jason.decode!()
    {:ok, %{supported_entities: entities}} = Obscura.Profile.fetch(:fast)
    opts = [profile: :fast, entities: entities, include_text: false, telemetry: false]
    internal = [profile: :deterministic_plus, requested_profile: :fast, include_text: false]

    # The release used inline records. Both later versions share all layouts.
    Code.ensure_loaded!(Postal)

    prepare =
      if function_exported?(Postal, :records, 2) do
        fn text -> apply(Postal, :records, [text, internal]) end
      else
        fn text -> apply(Postal, :inline_records, [text]) end
      end

    postal = fn text ->
      record = prepare.(text)
      Address.analyze_with_records(text, internal, record)
      Location.analyze_with_records(text, internal, record)
    end

    redact = fn text -> {:ok, %{status: :ran}} = Obscura.redact(text, opts) end

    results =
      for {ds, rows} <- data, into: %{} do
        texts = Enum.map(rows, &hd/1)
        {ds, %{postal: words(texts, postal), redact: words(texts, redact)}}
      end

    IO.write(Jason.encode!(results))
  end

  defp words(texts, call) do
    Enum.each(Enum.take(texts, 60), call)

    opts = %{
      type: :call_memory,
      pattern: [{__MODULE__, :invoke, 2}],
      report: :return,
      set_on_spawn: false
    }

    run = fn -> Enum.each(texts, &invoke(&1, call)) end
    count = length(texts)

    {:ok, {:call_memory, [{__MODULE__, :invoke, 2, [{_, ^count, allocated}]}]}} =
      :tprof.profile(run, opts)

    allocated
  end

  # Only trace this boundary so nested calls contribute to its allocation count.
  def invoke(text, call) do
    call.(text)
    :ok
  end
end

PostalAllocations.run()
