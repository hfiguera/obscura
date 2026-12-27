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
    ownership = Enum.flat_map(0..(div(count, 8) - 1), &ownership_records(&1, picker(seed, &1)))
    boundaries = Enum.flat_map(0..(div(count, 8) - 1), &boundary_records(&1, picker(seed, &1)))

    isolation = Enum.flat_map(0..(div(count, 8) - 1), &isolation_records(&1, picker(seed, &1)))

    Enum.with_index(original ++ extra ++ ownership ++ boundaries ++ isolation, fn row, id ->
      Map.put(row, :id, id)
    end)
  end

  defp picker(seed, id) do
    fn key, choices ->
      <<number::32, _::binary>> = :crypto.hash(:sha256, "#{seed}/#{id}/#{key}")
      Enum.at(choices, rem(number, length(choices)))
    end
  end

  defp build(family, parts, entities, reader) do
    {text, positions} = Enum.reduce(parts, {"", []}, &append/2)
    reader = if is_binary(reader), do: %{entity: :location, values: [reader]}, else: reader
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

  # Keep the earlier rows stable. Generate both the sensitive bytes and
  # the exact values each raw reader may receive from the original pieces.
  defp ownership_records(id, pick) do
    number = to_string(42 + id)
    road = pick.(:road, ["Oak Street", "Érable Lane", "Birch Road"])
    street = number <> " " <> road
    prefix = "Address: " <> street
    br = pick.(:wrap, ["\n", "\r\n  ", "\r"])
    unit = pick.(:split, ["Suite" <> br <> "205", "Apt." <> br <> "3C", "AptPH", "SuitePH1"])

    continuation =
      pick.(:continuation, [
        "PIN #{81_924 + id}",
        "Security Code #{81_924 + id}",
        "Toronto, ON, M5V 2T6",
        "Flat 9\rLondon SW1A 1AA"
      ])

    {city, region} =
      pick.(:region, [
        {"Berlin", "10115 Berlin"},
        {"Paris", "Paris (France)"},
        {"London", "London, SW1A 1AA"},
        {"Toronto", "Toronto, ON, M5V 2T6"},
        {"Denver", "Denver, 80203"}
      ])

    country = pick.(:nation, ["Canada", "New Zealand", "France"])

    personal =
      pick.(:personal, [
        "Full Name Jane Smith",
        "Mother's Maiden Name Baker",
        "Secret Phrase amber green purple"
      ])

    passport = {:pii, "K#{74_200_000 + id}"}
    sep = pick.(:separator, [" | ", "；", " — "])
    lives = "Jane lives at " <> street

    {template, values} =
      pick.(:template, [
        {["Here's Jane's address:\n", {:pii, street}, "\nPassport: ", passport], [street]},
        {["What is your address? It is ", {:pii, street}, sep, "Passport: ", passport], [street]},
        {[
           "Jane Smith\nAcme Inc\n",
           {:pii, street},
           "\nPassport: ",
           passport,
           "\nMobile: 202-555-0188"
         ], [street]},
        {["Jane lives at ", {:pii, street}, sep, "Passport: ", passport, ", Denver"],
         [number, road]}
      ])

    records = [
      {:wrapped_unit, [prefix, br, {:pii, unit}, br, {:pii, "Denver, CO 80203"}], :street_address,
       nil},
      {:cr_field, [prefix, "\r", {:pii, continuation}], :street_address, nil},
      {:locality, [prefix, ", ", {:pii, region}], :location, [city]},
      {:personal, [prefix, " | Country: ", {:pii, country}, " ", {:pii, personal}], :location,
       [country]},
      {:legacy_city, [lives, ", ", {:pii, city}, sep, "Passport: ", passport], :location, [city]},
      {:legacy_street, template, :street_address, values}
    ]

    for {family, parts, entity, values} <- records,
        filter <- [nil, [entity], [entity, :email], [:email]] do
      reader =
        if values && filter != [:email] && filter != nil, do: %{entity: entity, values: values}

      build(family, parts, filter, reader)
    end
  end

  # Exercise boundaries independently of the strict postal grammar.
  # A reader with no permitted values must never be invoked.
  defp boundary_records(id, pick) do
    number = to_string(id + 42)
    road = pick.(:local_road, ["Oak Street", "Érable Lane", "Forest Road"])
    street = number <> " " <> road
    prefix = "Address: " <> street
    city = pick.(:local_city, ["Denver", "Boston", "Montréal", "San José"])
    trailing = pick.(:trailing, ["\n\n", "\r\n  ", "\r\n\r\n", "\n\t\n"])
    split = pick.(:column, [" | ", " ; ", "｜", "；"])
    cell = pick.(:local_unit, ["; Apt 4B, ", " | Unit 5, ", ", Location: ", "；Suite D, "])
    middle = pick.(:middle, ["Building B", "Annex 32", "North Wing", "Tower D"])
    before = pick.(:lead, ["Send to this address: ", "Address: "])
    foreign = pick.(:foreign, ["Rue de la Paix", "Baker Mews", "Rue des Fleurs"])
    name = pick.(:person, ["Jane Smith", "Alex Kerr", "María López"])
    label = pick.(:code, [" - Door code ", " Lockbox ", " Room code ", " / Key safe "])

    records = [
      {:trailing_space, [before, {:pii, number <> " " <> foreign}, ", ", {:pii, city}, trailing],
       :location, [city]},
      {:intermediate,
       [
         prefix,
         "\r",
         {:pii, middle},
         "\r",
         {:pii, "Unit 3B"},
         "\r",
         {:pii, city <> ", MA 02108"}
       ], :street_address, [street]},
      {:city_cell, [prefix, cell, {:pii, city}], :location, [city]},
      {:columns, ["Address: ", {:pii, number}, split, {:pii, road}], :street_address, []},
      {:person_line,
       [{:pii, name}, split, "Passport: ", {:pii, "K#{74_200_000 + id}"}, "\n\n", street],
       :person, [name]},
      {:street_tail, ["Postal address: ", {:pii, street}, label, {:pii, to_string(81_726 + id)}],
       :street_address, [street]}
    ]

    for {family, parts, entity, values} <- records,
        filter <- [nil, [entity], [entity, :email], [:email]] do
      # In the trailing-space rows the city alone belongs to a location
      # filter. The default selection must protect the whole address.
      fields =
        if family == :trailing_space and filter != nil,
          do: List.update_at(parts, 1, &elem(&1, 1)),
          else: parts

      reader = if filter not in [nil, [:email]], do: %{entity: entity, values: values}
      build(family, fields, filter, reader)
    end
  end

  # Assert the same ownership under the default policy and isolated
  # entity selections. No inference from a candidate's spans or output.
  defp isolation_records(id, pick) do
    number = to_string(42 + id)
    street = number <> " " <> pick.(:street_name, ["Oak Street", "Érable Lane", "Birch Road"])
    prefix = "Address: " <> street <> ", "
    key = pick.(:access, ["Door Code", "Lockbox", "Room Code", "Key Safe", "Gate Code"])
    code = to_string(pick.(:digits, [4523, 81726, 123_456]) + id)
    extra = pick.(:extra, ["Jane Smith", "María López", "Unit 12345", "Apartment B", "Suite C"])
    city = pick.(:place, ["Denver", "San José", "Montréal"])
    region = pick.(:state, ["", ", CO", ", QC"])
    title = pick.(:title, ["Dr. ", "Ms. ", "Billing address: "])
    name = pick.(:contact, ["Jane Smith", "Alex Kerr"])
    label = pick.(:login, ["Passcode", "Password", "Username"])
    word = pick.(:word, ["Ruby", "Orchid", "JSMITH"])
    br = pick.(:name_break, ["\r", "\r\n  ", "\n"])
    area = pick.(:area, ["Town: ", "Ville: ", "Locality=", "Ort: "])
    locality = pick.(:ambiguous, [["Boise, ", {:pii, "ID #{83_702 + id}"}], [area, {:pii, city}]])

    middle =
      pick.(:bridge, [
        "Building B, Unit 3B",
        "Building B\rWest Wing\rUnit 3B",
        "Annex / East\rSuite 4"
      ])

    foreign = number <> " " <> pick.(:abroad, ["Rue de la Paix", "Rue des Fleurs", "Avenue Foch"])

    records = [
      {:access, ["Postal address: ", {:pii, street}, ", " <> key <> " ", {:pii, code}],
       :street_address, [street]},
      {:before_postcode, [prefix, {:pii, extra}, ", ", {:pii, city <> region <> ", 80203"}],
       :location, [city]},
      {:wrapped_login, [title, {:pii, name}, br <> label <> " ", {:pii, word}], :person, [name]},
      {:ambiguous_location, [prefix | locality], :location, []},
      {:cr_inline, ["Address: ", {:pii, foreign}, ", ", {:pii, "Paris"}, "\r", {:pii, "France"}],
       :location, ["Paris"]},
      {:cr_building,
       [
         "Address: ",
         {:pii, street},
         "\r",
         {:pii, middle},
         "\r",
         {:pii, "Boston, MA 02108"},
         "\rEnd"
       ], :street_address, [street]}
    ]

    for {family, parts, entity, values} <- records,
        filter <- [nil, [entity], [entity, :email], [:email]] do
      fields =
        if family == :cr_inline and filter != nil,
          do: List.replace_at(parts, 1, foreign),
          else: parts

      reader = if filter != [:email], do: %{entity: entity, values: values}
      build(family, fields, filter, reader)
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
