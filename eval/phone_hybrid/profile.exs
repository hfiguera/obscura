# Run in a dedicated VM. Tracing counts calls across processes without
# recording arguments. Keep it out of the timed comparison.
alias Obscura.Recognizer.Phone

entities = ~w(person location email phone us_ssn credit_card ip_address date_time)a
opts = [entities: entities, phone_parser: :hybrid, include_text: false, telemetry: false]

# A small caller heap and a parser hit on every request stress process creation.
for {kind, text} <- [
      international: "Call +358 50 123 4567",
      national: "Reach me on 02079460958"
    ] do
  us =
    Task.async(fn ->
      f = fn ->
        {:ok, [%{metadata: %{validation: :ex_phone_number}}]} =
          Obscura.analyze(text, [profile: :fast] ++ opts)
      end

      Enum.each(1..50, fn _ -> f.() end)
      {elapsed, :ok} = :timer.tc(fn -> Enum.each(1..1000, fn _ -> f.() end) end)
      elapsed / 1000
    end)
    |> Task.await(:infinity)

  IO.inspect(us, label: "#{kind} mean us")
end

data = IO.read(:stdio, :eof) |> Jason.decode!(strings: :copy)
texts = for {_, rows} <- data, [text, _] <- rows, do: text
direct = [profile: :deterministic_plus, requested_profile: :fast] ++ opts
run = fn -> Enum.each(texts, &Phone.analyze(&1, direct)) end
run.()

targets = [
  {Phone.Hybrid, :extend, 3},
  {Phone.Hybrid, :extend, 4},
  {Phone.Candidates, :scan, 2},
  {Phone.Hybrid, :eligible?, 4},
  {Phone.Hybrid, :eligible?, 5},
  {Phone.Formats, :context?, 2},
  {Phone.Formats, :trailing_label?, 2},
  {Phone.ExPhoneNumberValidator, :validate_hybrid, 2},
  {Phone.ExPhoneNumberValidator, :validate_hybrid, 3},
  {Phone.RegionPlans, :valid?, 2},
  {ExPhoneNumber, :parse, 2},
  {ExPhoneNumber, :is_valid_number?, 1},
  {:re, :compile, 2}
]

for target <- targets, do: :erlang.trace_pattern(target, true, [:call_count])
run.()

for target <- targets do
  {:call_count, count} = :erlang.trace_info(target, :call_count)
  :erlang.trace_pattern(target, false, [:call_count])
  if is_integer(count), do: IO.inspect({target, count})
end
