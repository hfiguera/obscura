defmodule Obscura.Eval.PrivacyHoldout.Cases do
  @moduledoc false
  # These are independent synthetic fields, not recognizer outputs. Compute
  # the gold offsets while assembling each record. No production parsing.
  @locales [
    {:en, "Bristol", "Recipient", "Elise Turner", "Reference"},
    {:es, "Córdoba", "Titular", "Íñigo Pérez", "Referencia"},
    {:fr, "Orléans", "Destinataire", "Chloé Rivière", "Référence"},
    {:pt, "Vitória", "Responsável", "Lúcia Nunes", "Referência"}
  ]
  @layouts [inline: " ", wrapped: "\n", card: "\r\n  "]
  @operators [:replace, :mask, :custom, :pseudonymize]
  @entities [:person, :reference, :email, :phone]

  def generate(seed) do
    combos =
      for locale <- @locales,
          layout <- @layouts,
          entity <- @entities,
          operator <- @operators,
          do: {locale, layout, entity, operator}

    original = Enum.map(Enum.with_index(combos), fn {combo, id} -> build(combo, id, seed) end)

    # Keep the original rows and IDs stable. Generate new records from
    # separate templates, including the positions of the breaks themselves.
    extra =
      for locale <- @locales,
          layout <- [:number_break, :inline_unit, :unknown_suffix, :location_field, :unit_break],
          variant <- [:first, :second],
          operator <- @operators,
          do: {locale, layout, variant, operator}

    original ++
      Enum.map(Enum.with_index(extra, length(original)), fn {combo, id} ->
        boundary(combo, id, seed)
      end)
  end

  defp build({{language, city, label, name, reference}, {layout, gap}, entity, op}, id, seed) do
    rng = :rand.seed_s(:exsss, {seed, id + 1, 177})
    {street, rng} = pick(["Birch Lane", "Maple Drive", "Cypress Way", "Alder Court"], rng)
    {unit, rng} = pick(["", ", #9", ", Apt. 8", ", Unit 3A"], rng)
    {separator, rng} = pick([" | ", "; ", " |\t", ";"], rng)
    {mark, rng} = pick([": ", "=", " = "], rng)
    {policy, rng} = pick([:implicit, :prefer_longer, :prefer_higher_confidence], rng)
    {number, _} = :rand.uniform_s(899, rng)

    {key, secret} =
      case entity do
        :person ->
          {label, name}

        :reference ->
          {reference, "ZX-#{1000 + number}-K"}

        :email ->
          {"Email", "member#{number}@example.org"}

        :phone ->
          {"Phone", "415-555-01" <> String.pad_leading(to_string(rem(number, 100)), 2, "0")}
      end

    prefix = if layout == :card, do: "📦\nShipping Address: ", else: "Address: "
    address = "#{100 + number} " <> street <> unit <> "," <> gap <> city
    before = prefix <> address <> separator <> key <> mark
    text = before <> secret <> "\n-- end --"

    %{
      id: id,
      language: language,
      layout: layout,
      entity: entity,
      operator: op,
      policy: policy,
      text: text,
      secret: secret,
      address: address,
      address_start: byte_size(prefix),
      address_end: byte_size(prefix <> address),
      first: byte_size(before),
      last: byte_size(before <> secret)
    }
  end

  defp boundary({{language, city, _, name, _}, layout, variant, operator}, id, seed) do
    rng = :rand.seed_s(:exsss, {seed, id + 1, 965})
    {number, rng} = :rand.uniform_s(899, rng)
    {gap, rng} = pick(["\n", "\r\n ", "\n  "], rng)
    {street, rng} = pick(["Ash Avenue", "Pine Court", "Birch Road"], rng)
    {different, rng} = pick(["Bay Terrace", "Juniper Place", "Rue des Pins"], rng)
    {policy, rng} = pick([:implicit, :prefer_longer, :prefer_higher_confidence], rng)
    {compact, _} = pick(["Apt5C", "Ste718", "Suite24"], rng)
    first? = variant == :first
    separator = if first?, do: "｜", else: "；"
    building = Integer.to_string(number + 100)
    locality = city <> ", CA 94016"
    unit = if first?, do: "Suite (5C)", else: compact

    {prefix, address, between, following} =
      case layout do
        :number_break ->
          {"Address: ", building <> gap <> street <> gap <> "Suite 56" <> gap <> locality,
           separator, ""}

        :inline_unit ->
          road = if first?, do: street, else: different
          {"Send to this address: ", building <> " " <> road <> "; Apt 7C, " <> city, " | ", ""}

        :unknown_suffix ->
          {"Address: ", building <> " " <> different <> ", " <> city, separator, ""}

        :location_field ->
          {"Address: ", building <> " " <> street, " | Country: France" <> separator, ""}

        :unit_break ->
          {"Address: ", building <> " " <> street <> gap <> unit, " | ", gap <> locality}
      end

    {entity, key, secret} =
      if first?,
        do: {:passport, "Passport：", "P#{10_000_000 + number}"},
        else: {:person, "", name}

    before = prefix <> address <> between <> key
    text = before <> secret <> following <> "\n-- end --"
    location? = layout == :location_field

    %{
      id: id,
      language: language,
      layout: layout,
      entity: entity,
      operator: operator,
      policy: policy,
      text: text,
      secret: secret,
      address: address,
      address_start: byte_size(prefix),
      address_end: byte_size(prefix <> address),
      first: byte_size(before),
      last: byte_size(before <> secret),
      locality: if(following != "", do: locality),
      reader: if(location?, do: :location, else: :street_address)
    }
  end

  defp pick(values, rng) do
    {n, rng} = :rand.uniform_s(length(values), rng)
    {Enum.at(values, n - 1), rng}
  end
end
