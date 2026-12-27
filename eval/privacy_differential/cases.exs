defmodule Obscura.Eval.PrivacyDifferential.Cases do
  @moduledoc false

  # Generate gold byte positions from the pieces, independently of the
  # recognizers. Draw each dimension separately so cases are reproducible
  # across OTP versions and changing one dimension leaves the others alone.
  def generate(seed, count) do
    for id <- 0..(count - 1) do
      pick = fn key, choices ->
        <<number::32, _::binary>> = :crypto.hash(:sha256, "#{seed}/#{id}/#{key}")
        Enum.at(choices, rem(number, length(choices)))
      end

      name = pick.(:city, ["Las Cruces", "Fairfield", "Saint Paul", "Montréal"])
      {family, parts} = record(id, pick, {:pii, name})
      {text, positions} = Enum.reduce(parts, {"", []}, &append/2)
      expected = if family == :mixed, do: name
      {id, family, text, positions, expected}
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
