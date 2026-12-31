defmodule Obscura.Recognizer.Phone.RegionPlans do
  @moduledoc false

  alias ExPhoneNumber.Metadata

  @types ~w(premium_rate toll_free shared_cost voip personal_number pager uan voicemail fixed_line mobile)a

  # The metadata layout and prefix rules are internal to ex_phone_number.
  # Defer to the adapter on other versions or unsupported metadata.
  def load do
    if Application.spec(:ex_phone_number, :vsn) == ~c"0.4.12" do
      revision = {__MODULE__.module_info(:md5), Metadata.module_info(:md5)}

      case :persistent_term.get(__MODULE__, nil) do
        {^revision, plans} -> plans
        _ -> load_once(revision)
      end
    else
      %{}
    end
  end

  # During a cold start other requests can still use the original parser.
  defp load_once(revision) do
    build = fn ->
      case :persistent_term.get(__MODULE__, nil) do
        {^revision, plans} -> plans
        _ -> prepare(revision)
      end
    end

    case :global.trans({__MODULE__, self()}, build, [node()], 0) do
      :aborted -> %{}
      plans -> plans
    end
  end

  # One bounded table built exclusively from dependency metadata. Never
  # retain a caller's region list, phone digits or validation results.
  defp prepare(revision) do
    plans =
      for {code, regions} <- ExPhoneNumber.country_code_to_region_code_map(),
          {region, plan} <- compile_group(code, regions),
          into: %{},
          do: {region, plan}

    :persistent_term.put(__MODULE__, {revision, plans})
    plans
  end

  # A region is a dialing origin. A shared code can resolve to a different
  # territory, so check the union of their general patterns before parsing.
  defp compile_group(code, regions) do
    group = Enum.map(regions, &Metadata.get_for_region_code/1)
    possible = compile_patterns(Enum.map(group, & &1.general.national_number_pattern))

    for metadata <- group do
      types =
        for key <- @types,
            desc = Map.fetch!(metadata, key),
            desc.possible_lengths != [-1],
            desc.national_number_pattern not in [nil, "NA"],
            do: desc.national_number_pattern

      plan = %{
        code: Integer.to_string(code),
        possible: possible,
        international: prefix(metadata.international_prefix),
        national: prefix(metadata.national_prefix_for_parsing),
        transform: metadata.national_prefix_transform_rule,
        general: compile_patterns([metadata.general.national_number_pattern]),
        types: compile_patterns(types)
      }

      {metadata.id, plan}
    end
  rescue
    # Non-geographic calling codes and incomplete metadata use the adapter.
    _ -> []
  end

  defp compile_patterns([_ | _] = patterns) do
    source = patterns |> Enum.uniq() |> Enum.join("|")
    Regex.compile!("\\A(?:#{source})\\z")
  end

  defp prefix(nil), do: nil
  defp prefix(pattern), do: Regex.compile!("\\A(?:#{pattern})")

  # Prefix transformations and international dialing can change the
  # territory or rewrite the digits. Always let the parser decide those.
  def possible?(nil, _digits), do: true

  def possible?(plan, digits) do
    String.starts_with?(digits, plan.code) or
      (plan.international != nil and Regex.match?(plan.international, digits)) or
      fits?(plan, digits) or fits_without_prefix?(plan, digits)
  end

  defp fits_without_prefix?(%{national: nil}, _digits), do: false

  defp fits_without_prefix?(plan, digits) do
    case Regex.run(plan.national, digits, return: :index, capture: :first) do
      [{0, size}] ->
        plan.transform != nil or fits?(plan, binary_part(digits, size, byte_size(digits) - size))

      nil ->
        false
    end
  end

  # Multiple leading zeros can be reinterpreted during normalization.
  defp fits?(_plan, "00" <> _rest), do: true
  defp fits?(plan, digits), do: Regex.match?(plan.possible, digits)

  # The dependency selects the actual territory. Its 0.4.12 validity check
  # requires the general pattern and at least one supported number type.
  def valid?(%{italian_leading_zero: true} = number, _plan),
    do: ExPhoneNumber.is_valid_number?(number)

  def valid?(number, nil), do: ExPhoneNumber.is_valid_number?(number)

  def valid?(number, plan) do
    digits = Integer.to_string(number.national_number)

    Integer.to_string(number.country_code) == plan.code and
      Regex.match?(plan.general, digits) and Regex.match?(plan.types, digits)
  end
end
