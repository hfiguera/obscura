# Paired synthetic inputs. Hold the field layout and value constant while
# changing the spelling of a place. Print aggregate counts only.
defmodule ReaderVariants do
  @behaviour Obscura.Operator.Custom

  @pairs [
    {:plain, ~w(Bogota Medellin Bucuresti Goteborg Malaga Zurich)},
    {:diacritics, ~w(Bogotá Medellín București Göteborg Málaga Zürich)},
    {:english, ~w(Athens Cairo Tokyo Seoul Taipei Mumbai)},
    {:local, ~w(Αθήνα القاهرة 東京 서울 台北 मुंबई)}
  ]

  @impl true
  def apply(value, %{entity: :location}, %{owner: pid, city: city, ref: ref}) do
    send(pid, {ref, value == city})
    {:ok, "[PLACE]"}
  end

  def run do
    {:ok, runtime} = Obscura.Profile.prepare(:efficient, offline: true)

    try do
      counts =
        for {group, places} <- @pairs do
          rows =
            for place <- places,
                key <- [" | PIN ", "；Passcode: ", " | Dossier = ", " — Key Ref："],
                value <- ["789354", "Amber31"] do
              check(runtime, place, key, value)
            end

          unexpected = Enum.count(rows, & &1.unexpected)
          visible = Enum.count(rows, & &1.visible)
          exact = Enum.count(rows, & &1.exact)

          IO.puts(
            "#{group}  rows=#{length(rows)}  exact=#{exact}  unexpected=#{unexpected}  visible=#{visible}"
          )

          unexpected
        end

      if Enum.sum(counts) > 0, do: raise("Location operator received an unexpected value")
    after
      Obscura.Spacy.Serving.stop(runtime.resources.spacy)
    end
  end

  defp check(runtime, city, key, value) do
    ref = make_ref()
    op = %{type: :custom, module: __MODULE__, options: %{owner: self(), ref: ref, city: city}}

    {:ok, result} =
      Obscura.redact("Address: " <> city <> key <> value,
        profile: runtime,
        entities: [:location],
        operators: %{location: op}
      )

    calls = collect(ref)

    %{
      exact: calls == [true],
      unexpected: calls not in [[], [true]],
      visible: String.contains?(result.text, value)
    }
  end

  defp collect(ref) do
    receive do
      {^ref, exact} -> [exact | collect(ref)]
    after
      0 -> []
    end
  end
end

ReaderVariants.run()
