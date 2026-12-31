defmodule Obscura.Recognizer.Phone.ExPhoneNumberValidator do
  @moduledoc """
  Optional `ex_phone_number` validator for parser-backed phone recognition.

  This module intentionally keeps `ex_phone_number` optional. If the dependency
  is not available, validation returns a safe missing-dependency error.
  """

  alias Obscura.Internal.AdapterOptions
  alias Obscura.Recognizer.Phone.RegionPlans

  @default_regions ["US", "GB", "DE", "FR", "IL", "IN", "CA", "BR", "JP", "CN"]

  @doc """
  Validates a phone candidate using `ex_phone_number`.
  """
  @spec valid?(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def valid?(value, opts) when is_binary(value) and is_list(opts) do
    with :ok <- AdapterOptions.validate(opts, :phone), do: validate(value, opts, :full)
  end

  @doc false
  def validate_hybrid(value, digits, opts) do
    # Regional parsing builds many short-lived regexes. Keep that garbage
    # off the caller's heap, especially when it holds an entire batch.
    # Only one candidate is in flight, with no shared cache of phone data.
    parent = self()
    regions = Keyword.get(opts, :phone_regions, [])

    {pid, ref} =
      spawn_monitor(fn ->
        result = validate(value, [phone_regions: regions], {:hybrid, digits})
        send(parent, {self(), result})
      end)

    receive do
      {^pid, result} ->
        Process.demonitor(ref, [:flush])
        result

      {:DOWN, ^ref, :process, ^pid, _reason} ->
        raise "phone validation failed"
    end
  end

  defp validate(value, opts, mode) do
    if Code.ensure_loaded?(ExPhoneNumber) do
      validate_with_parser(value, opts, mode)
    else
      {:error, {:missing_optional_dependency, :ex_phone_number}}
    end
  end

  defp validate_with_parser(value, opts, mode) do
    value = normalize_extension(value)

    value
    |> regions(opts)
    |> find_match(value, mode)
    |> case do
      nil -> {:error, :invalid_phone_number}
      metadata -> {:ok, metadata}
    end
  end

  defp find_match(regions, value, :full),
    do: Enum.find_value(regions, &valid_parse(value, &1, :full))

  defp find_match(regions, value, {:hybrid, digits}) do
    plans = RegionPlans.load()

    Enum.find_value(regions, fn region ->
      if RegionPlans.possible?(plans[region], digits), do: valid_parse(value, region, plans)
    end)
  end

  defp valid_parse(value, region, mode) do
    case ExPhoneNumber.parse(value, region) do
      {:ok, number} -> validated_metadata(number, region, mode)
      _error -> nil
    end
  rescue
    _error -> nil
  end

  defp validated_metadata(number, _origin, plans) when is_map(plans) do
    region = ExPhoneNumber.Metadata.get_region_code_for_number(number)
    if RegionPlans.valid?(number, plans[region]), do: provenance(region)
  end

  defp validated_metadata(number, origin, :full) do
    if ExPhoneNumber.is_valid_number?(number) do
      region = ExPhoneNumber.Metadata.get_region_code_for_number(number)

      Map.merge(provenance(region), %{
        parsed_with_region: origin,
        phone_e164: ExPhoneNumber.format(number, :e164),
        phone_number_type: ExPhoneNumber.get_number_type(number)
      })
    end
  end

  # The hybrid fallback only needs provenance. Avoid formatting a second
  # copy of the number and repeating the parser's number type lookup.
  defp provenance(region) do
    %{
      validation: :ex_phone_number,
      phone_region: region,
      context_words: ["phone", "number", "telephone", "cell", "cellphone", "mobile", "call"]
    }
  end

  defp regions(value, opts) do
    if String.trim_leading(value) |> String.starts_with?("+") do
      [nil]
    else
      case Keyword.get(opts, :phone_regions, @default_regions) do
        [] -> @default_regions
        regions -> regions
      end
      |> List.wrap()
      |> Enum.map(&normalize_region/1)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
    end
  end

  defp normalize_region(region) when is_atom(region),
    do: region |> Atom.to_string() |> normalize_region()

  defp normalize_region("UK"), do: "GB"
  defp normalize_region(region) when is_binary(region), do: String.upcase(region)
  defp normalize_region(_region), do: nil

  defp normalize_extension(value) do
    Regex.replace(~r/\s*(?:ext\.?|extension|x)\s*(\d{1,7})\s*$/iu, value, " ext. \\1")
  end
end
