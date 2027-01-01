defmodule Obscura.Eval.BusinessIdentifiers do
  @moduledoc false

  alias Obscura.Recognizer.PatternDefinition

  # These formats and labels belong to this fictional application.
  @labels [
    employee_id: ["employee ID", "employee_id", "employee number", "employee no.", "staff ID"],
    customer_id: ["customer ID", "customer_id", "client number"],
    account: ["account", "account number", "account no."]
  ]

  def options(mode) do
    entities = Keyword.keys(@labels)

    reserved =
      PatternDefinition.new!(
        name: :reserved_account,
        entity: :account,
        patterns: [%{name: :reserved, regex: ~r/\bAB-[0-9]{2}-[0-9]{5}\b/u, score: 0.99}]
      )

    rules =
      for {entity, labels} <- @labels do
        pattern = %{name: :numeric, regex: ~r/\b[0-9]{6}\b/u, score: 0.75}

        {pattern, extra} =
          case mode do
            :nearby -> {Map.put(pattern, :requires_context, true), []}
            :label -> {pattern, [context_policy: [require_label: true, max_gap: 16]]}
          end

        PatternDefinition.new!(
          [name: entity, entity: entity, context: labels, patterns: [pattern]] ++ extra
        )
      end

    [entities: entities, recognizers: [reserved | rules], include_text: false, telemetry: false]
  end

  # Tuples annotate only the intended value, even when the same bytes occur twice.
  def samples do
    [
      ["Employee ID: ", {:employee_id, "483921"}],
      ["employee_id=", {:employee_id, "000742"}],
      ["Employee number is ", {:employee_id, "483921"}, "."],
      ["Employee No. ", {:employee_id, "923177"}],
      ["STAFF ID #", {:employee_id, "164825"}],
      ["Zoë — Employee ID:\t", {:employee_id, "594820"}, "."],
      ["Customer ID: ", {:customer_id, "281936"}],
      ["customer_id=", {:customer_id, "109387"}, "&page=3"],
      ["Client number\t", {:customer_id, "679281"}],
      ["Account: ", {:account, "246801"}],
      ["Account number is ", {:account, "008427"}],
      ["Account no. # ", {:account, "940812"}],
      ["Please call about ", {:account, "AB-24-10293"}, " on Friday."],
      ["Account: ", {:account, "AB-31-77812"}, " / ticket 458290"],
      ["Employee ID: ", {:employee_id, "483921"}, ", order: 672184"],
      ["Employee ID: ", {:employee_id, "483921"}, "\nOrder: 672184"],
      ["Ticket 672184 for employee ID: ", {:employee_id, "483921"}],
      ["Order: 483921, Employee ID: ", {:employee_id, "483921"}],
      ["Customer ID: ", {:customer_id, "297154"}, " | build 110293"],
      ["Account: ", {:account, "173295"}, ", invoice: 224678"],
      ["Employee ID: ", {:employee_id, "483921"}, ", Customer ID: ", {:customer_id, "672184"}],
      ["Client number: ", {:customer_id, "672184"}, " / Account: ", {:account, "308674"}],
      ["Account: ", {:account, "385102"}, "\r\nStaff ID: ", {:employee_id, "772814"}],
      ["Employee ID: ", {:employee_id, "124567"}, " and employee ID: ", {:employee_id, "987123"}],
      ["📞 customer_id=", {:customer_id, "904218"}, " employee_id=", {:employee_id, "492163"}],
      ["Employee placed order 483921"],
      ["Employee ID: unavailable\nOrder: 483921"],
      ["Employee ID:\n483921"],
      ["Employee ID:\r\n483921"],
      ["Employee ID:                  483921"],
      ["Employee ID: order 483921"],
      ["Employee ID pending, ticket 483921"],
      ["Customer ID missing. Build version 483921"],
      ["Customer ID: N/A | order: 483921"],
      ["Account closed. Ticket: 483921"],
      ["Account # unknown 483921"],
      ["483921 is the previous customer ID"],
      ["Order: 483921"],
      ["Build version 483921"],
      ["Invoice 483921 and ticket 672184"],
      ["483921"],
      ["FormerEmployee ID: 483921"],
      ["test_employee_id=483921"],
      ["Customer ID: 4839217"],
      ["Staff ID: A483921"],
      ["Employee ID: 483921B"],
      ["Account: 48392"],
      ["Please call about CD-24-10293 on Friday."],
      ["Order: AB-24-102930"],
      ["No identifiers here."]
    ]
    |> Enum.map(&sample/1)
  end

  defp sample(parts) do
    {text, spans} =
      Enum.reduce(parts, {"", []}, fn
        {entity, value}, {text, spans} ->
          span = %{
            entity: entity,
            byte_start: byte_size(text),
            byte_end: byte_size(text) + byte_size(value)
          }

          {text <> value, [span | spans]}

        literal, {text, spans} ->
          {text <> literal, spans}
      end)

    %{text: text, spans: Enum.reverse(spans)}
  end
end
