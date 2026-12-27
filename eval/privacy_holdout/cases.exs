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

    combos
    |> Enum.with_index()
    |> Enum.map(fn {combo, id} -> build(combo, id, seed) end)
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

  defp pick(values, rng) do
    {n, rng} = :rand.uniform_s(length(values), rng)
    {Enum.at(values, n - 1), rng}
  end
end
