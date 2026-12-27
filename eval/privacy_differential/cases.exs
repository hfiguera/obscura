defmodule Obscura.Eval.PrivacyDifferential.Cases do
  @moduledoc false

  # Generate gold byte positions from the pieces, independently of the
  # recognizers. Draw each dimension separately so cases are reproducible
  # across OTP versions and changing one dimension leaves the others alone.
  def generate(seed, count) do
    original =
      for id <- 0..(count - 1) do
        pick = picker(seed, id)
        name = pick.(:city, ["Las Cruces", "Fairfield", "Saint Paul", "Montréal"])
        {family, parts} = record(id, pick, {:pii, name})
        build(family, parts, nil, if(family == :mixed, do: name))
      end

    # Append variants without changing the draws or IDs of the v1 corpus.
    extra = Enum.flat_map(0..(div(count, 8) - 1), &filtered_records(&1, picker(seed, &1)))
    Enum.with_index(original ++ extra, fn row, id -> Map.put(row, :id, id) end)
  end

  defp picker(seed, id) do
    fn key, choices ->
      <<number::32, _::binary>> = :crypto.hash(:sha256, "#{seed}/#{id}/#{key}")
      Enum.at(choices, rem(number, length(choices)))
    end
  end

  defp build(family, parts, entities, reader) do
    {text, positions} = Enum.reduce(parts, {"", []}, &append/2)
    %{family: family, text: text, positions: positions, entities: entities, reader: reader}
  end

  defp filtered_records(id, pick) do
    street =
      "Address: #{id + 42} " <> pick.(:road_name, ["Oak Street", "Pine Lane", "Birch Road"])

    unit = pick.(:compact, ["AptB", "SuiteA", "SteC", "AptNo. 4", "UnitB2"])
    br = pick.(:unit_break, ["\n", "\r", "\r\n  "])
    passport = {:pii, "K#{74_200_000 + id}"}
    country = pick.(:country, ["Canada", "France", "New Zealand"])
    key = pick.(:credential, [" PIN ", " - Security Code ", " - Verification Code ", " OTP "])
    marker = pick.(:field, [" | Country: ", "; Destination: ", ", Birthplace: "])

    {city, postcode} =
      pick.(:post, [
        {"London", "SW1A 1AA"},
        {"Toronto", "M5V 2T6"},
        {"Amsterdam", "1012 AB"},
        {"Montréal", "H2X 1Y4"}
      ])

    address_filters = [nil, [:street_address], [:street_address, :location]]
    location_filters = [nil, [:location], [:location, :email]]

    records = [
      {:compact, [street, br, {:pii, unit}, br, {:pii, "Denver, CO 80203"}], address_filters,
       nil},
      {:carriage_return, [street, "\rPassport: ", passport, "\r", {:pii, "Toronto, ON M5V 2T6"}],
       address_filters, nil},
      {:credential, [street, marker, {:pii, country}, key, {:pii, to_string(81_924 + id)}],
       location_filters, country},
      {:postcode, [street, ", ", {:pii, city}, " ", {:pii, postcode}], location_filters, city}
    ]

    for {family, parts, filters, name} <- records, entities <- filters ++ [[:email]] do
      reader = if entities && :location in entities, do: name
      build(family, parts, entities, reader)
    end
  end

  defp append({:pii, value}, {text, positions}) do
    first = byte_size(text)

    bytes =
      for i <- first..(first + byte_size(value) - 1),
          :binary.at(value, i - first) not in [9, 10, 13, 32],
          do: i

    {text <> value, positions ++ bytes}
  end

  defp append(value, {text, positions}), do: {text <> value, positions}

  defp record(id, pick, city) do
    prefix =
      pick.(:prefix, ["Address: ", "Shipping address: ", "Postal address: ", "📪\nAddress: "])

    br = pick.(:break, ["\n", "\r", "\r\n  ", "\n\n", "\n\t"])
    space = pick.(:space, [" ", "\t", "\u00A0", br])
    sep = pick.(:sep, [" | ", ", ", "；", " / ", " — ", " • ", "  ", "\t", "｜"])

    street =
      {:pii,
       "#{id + 101} " <>
         pick.(:street, ["Harbor Street", "Pine Lane", "Forest Ave.", "Lincoln Ct"])}

    unit = {:pii, pick.(:unit, ["Suite 123", "Apt. 51", "APT 4C", "Ste1200"])}
    code = {:pii, "K#{74_200_000 + id}"}

    postal = [
      br,
      city,
      ",",
      space,
      {:pii, "CO"},
      pick.(:zip, [space, br, " "]),
      {:pii, to_string(10_000 + id)}
    ]

    label = pick.(:label, ["Passport: ", "Passport：", "Ref #", "Account number ", ""])
    email = {:pii, "q#{id}@example.org"}

    case rem(id, 8) do
      0 ->
        {:postal, [prefix, street] ++ postal}

      1 ->
        {:unit, [prefix, street, br, unit] ++ postal}

      2 ->
        {:card,
         ["Name: ", {:pii, "Alex Kerr"}, br, "Email: ", email, br, "Address: ", street, br, unit] ++
           postal}

      3 ->
        {:adjacent, [prefix, street, sep, label, code]}

      4 ->
        key = pick.(:key, [", Country: ", " | Birthplace: ", "; Destination: "])
        {:mixed, [prefix, street, key, city, sep, label, code]}

      5 ->
        road = pick.(:road, ["Elm Terrace", "Rue du Temple", "Ferry Parkway"])
        key = pick.(:key, ["Postal Code: ", "Gate code: ", "Unit: ", "Delivery PIN: "])
        {:international, [prefix, {:pii, "#{id + 101} " <> road}, ", ", city, sep, key, code]}

      6 ->
        {:contact, [prefix, street, br, unit, sep, "Passport: ", code] ++ postal}

      7 ->
        {:identifiers,
         [
           "Email ",
           email,
           sep,
           "SSN: ",
           {:pii, "219-35-1234"},
           sep,
           "Card: ",
           {:pii, "4111 1111 1111 1111"}
         ]}
    end
  end
end
