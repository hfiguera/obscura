defmodule Obscura.Recognizer.Address do
  @moduledoc """
  Context-limited recognizer for street addresses and postal components.

  Uses explicit address fields, street suffixes and structured postal blocks
  to distinguish address components from unrelated names and numbers.
  """

  @behaviour Obscura.Recognizer

  alias Obscura.Analyzer.Result
  alias Obscura.Internal.ResultText
  alias Obscura.Recognizer.Cues
  alias Obscura.Recognizer.Deterministic
  alias Obscura.Recognizer.Fields
  alias Obscura.Recognizer.Postal
  alias Obscura.Recognizer.Postal.Components

  @billing_address ~r/billing address:\s+[^\n]+\n\s*(\d+)\s+(.+? road)\s+(suite \d+)\n\s*([^\n]+)\n\s*(nan)\n\s*(\d{5})/iu
  @billing_address_with ~r/billing address with\s+(.+?)\s+for this card:/isu
  @lives_on_street ~r/\blives on\s+(.+?)\s+street\b/iu
  @lives_at_address ~r/\blives at\s+(\d+)\s+([^,\n]+),\s*([^\n,]+)/iu
  @zip_context ~r/\bZIP:\s*(\d{5}(?:-\d{4})?)\b/u
  @labeled_address ~r/(?:\A|[\r\n])\h*(?:address|shipping address|billing address|mailing address|postal address):\s*(?=\d)/iu
  @contact_card_address ~r/(?:\A|[\r\n])\h*(?:name|full name):\h*[^\r\n]+\R\h*(?:email|phone|mobile|tel):\h*[^\r\n]+\R\h*address:\s*(?=\d)/iu
  @prefixed_contact_block ~r/\A\?\?\?\s+[^\n]+\n\?\?\?\s+[^\n]+\n\?\?\?\s+(\d+)\s+(.+?)\n\?\?\?\s+((?:Apt\.|Suite)\s+\d+)\n\?\?\?\s+[^\n]+\n\?\?\?\s+[^\s]+\s+(\d{5})\s*\z/isu
  @postal_block ~r/\A[^\n]+\n\n\s*(\d+)\s+(.+?)\n\s*((?:apt\.|suite)\s+\d+)\n\s*[^\n]+\n\s+[^\s]+\s+(\d{5})/iu
  @two_addresses ~r/\baddresses,\s+here they are:\s*(.+?),\s+and\s+(.+)\z/isu
  @promised_address ~r/\bhere'?s\s+[\p{L}'-]+(?:'s)?\s+address:\s*\n+\s*(.+)\z/isu
  @please_return ~r/\bplease return to\s+(.+?)\s+in case of an issue\./isu
  @bus_station_on ~r/\bbus station is on\s+(.+?)\z/iu
  @lived_addresses ~r/\bI once lived in\s+(.+?)\.\s+I now live in\s+(.+)\z/isu
  @address_question ~r/\bWhat is your address\?\s*it is\s+(.+)\z/iu
  @restaurant_at ~r/\bThe restaurant is at\s+(\d+)\s+(.+)\z/iu
  @restaurant_located_at ~r/\bThe restaurant is located at\s+(.+?)\.\s+It serves\b/isu
  @standalone_postal_block ~r/\A(\d+)\s+(.+?)\n\s*((?:Suite|Apt\.) \d+)\n\s*[^\n]+\n\s*[^\s]+\s+(\d{5})\s*\z/iu
  @change_address_to ~r/\baddress to\s+(.+?)\s+for post mail\?/iu
  @contact_org_block ~r/\A[^\n]+\n[^\n]+\n(.+?)(?=\r?\n(?:Mobile:|Desk:|Fax:|\d|\+))/isu

  @impl true
  def name, do: :address

  @impl true
  def supported_entities, do: [:street_address]

  @impl true
  def entity, do: :street_address

  @impl true
  def analyze(text, opts) when is_binary(text) and is_list(opts) do
    if Deterministic.enabled?(opts, :street_address) do
      analyze_with_records(text, opts, Postal.records(text, opts))
    else
      []
    end
  end

  @doc false
  def analyze_with_records(text, opts, postal) do
    fields = address_fields(text, opts, postal)
    components = Components.scan(text, fields, postal.cues)
    existing = fields ++ Enum.map(components, &result(text, &1, :postal_component, opts))
    extra = Components.fill_gaps(postal.streets, existing)
    existing ++ Enum.map(extra, &result(text, &1, :postal_layout, opts))
  end

  @postal_rules [
    {"billing", :billing},
    {"address:", :inline},
    {"lives", :lives},
    {"zip:", :zip},
    {"address", :labeled},
    {:block, :block},
    {"address", :described},
    {"please return", :return},
    {"bus station", :station},
    {"lived", :lived},
    {"address", :question},
    {"restaurant", :restaurant},
    {:block, :standalone},
    {"address", :change},
    {:multiline, :contact}
  ]

  @doc false
  def postal_rules, do: @postal_rules

  defp address_fields(text, opts, postal) do
    Cues.run(postal.cues, @postal_rules, fn
      :billing ->
        billing_spans(text, opts) ++ billing_address_with_spans(text, opts)

      :inline ->
        inline_spans(text, opts, postal.inline)

      :lives ->
        lives_on_street_spans(text, opts) ++ lives_at_address_spans(text, opts)

      :zip ->
        zip_context_spans(text, opts)

      :labeled ->
        labeled_spans(text, opts)

      :block ->
        prefixed_contact_block_spans(text, opts) ++ postal_block_spans(text, opts)

      :described ->
        two_address_spans(text, opts) ++
          capture_spans(text, @promised_address, :promised_address, opts)

      :return ->
        capture_spans(text, @please_return, :please_return, opts)

      :station ->
        capture_spans(text, @bus_station_on, :bus_station_on, opts)

      :lived ->
        lived_address_spans(text, opts)

      :question ->
        capture_spans(text, @address_question, :address_question, opts)

      :restaurant ->
        restaurant_at_spans(text, opts) ++
          capture_spans(text, @restaurant_located_at, :restaurant_located_at, opts)

      :standalone ->
        standalone_postal_block_spans(text, opts)

      :change ->
        capture_spans(text, @change_address_to, :change_address_to, opts)

      :contact ->
        contact_block_spans(text, opts)
    end)
  end

  defp billing_spans(text, opts) do
    @billing_address
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, building, street, suite, _city, state, postal] ->
      [building, street, suite, state, postal]
      |> Enum.map(&result(text, &1, :address_block, opts))
    end)
  end

  defp billing_address_with_spans(text, opts) do
    @billing_address_with
    |> Regex.scan(text, return: :index)
    |> Enum.map(fn [_full, address] -> result(text, address, :billing_address_with, opts) end)
  end

  defp inline_spans(text, opts, records) do
    Enum.flat_map(records, fn record ->
      number = inline_result(text, record.building, record.partial?, opts)

      if record.street do
        name = inline_result(text, record.street, record.partial?, opts)
        [number, Fields.attach(name, record)]
      else
        [Fields.attach(number, record)]
      end
    end)
  end

  defp inline_result(text, span, partial?, opts) do
    text |> build_result(span, :inline_address, opts) |> mark_partial(partial?)
  end

  defp lives_on_street_spans(text, opts) do
    @lives_on_street
    |> Regex.scan(text, return: :index)
    |> Enum.map(fn [_full, street] -> result(text, street, :lives_on_street, opts) end)
  end

  defp lives_at_address_spans(text, opts) do
    @lives_at_address
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, building, street, _city] ->
      [
        result(text, building, :lives_at_address, opts),
        result(text, street, :lives_at_address, opts)
      ]
    end)
  end

  defp zip_context_spans(text, opts) do
    @zip_context
    |> Regex.scan(text, return: :index)
    |> Enum.map(fn [_full, postal] -> result(text, postal, :zip_context, opts) end)
  end

  defp labeled_spans(text, opts) do
    anchors =
      for {regex, pattern} <- [
            {@labeled_address, :labeled_address},
            {@contact_card_address, :contact_card_address}
          ],
          [{pos, size}] <- Regex.scan(regex, text, return: :index),
          do: {pos + size, pattern}

    fields = Postal.parse_many(text, Enum.map(anchors, &elem(&1, 0)))

    for {first, pattern} <- anchors, field = fields[first] do
      address = build_result(text, field.span, pattern, opts)
      Fields.attach(address, field) |> mark_partial(field[:partial?] == true)
    end
  end

  defp mark_partial(address, true), do: put_in(address.metadata[:partial_field], true)
  defp mark_partial(address, false), do: address

  defp prefixed_contact_block_spans(text, opts) do
    @prefixed_contact_block
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, building, street, apartment, postal] ->
      [building, street, apartment, postal]
      |> Enum.map(&result(text, &1, :prefixed_contact_block, opts))
    end)
  end

  defp postal_block_spans(text, opts) do
    @postal_block
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, building, street, apartment, postal] ->
      [building, street, apartment, postal]
      |> Enum.map(&result(text, &1, :postal_block, opts))
    end)
  end

  defp two_address_spans(text, opts) do
    @two_addresses
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, first, second] ->
      [
        result(text, first, :two_addresses, opts),
        result(text, second, :two_addresses, opts)
      ]
    end)
  end

  defp lived_address_spans(text, opts) do
    @lived_addresses
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, previous, current] ->
      [
        result(text, previous, :lived_addresses, opts),
        result(text, current, :lived_addresses, opts)
      ]
    end)
  end

  defp restaurant_at_spans(text, opts) do
    @restaurant_at
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, building, street] ->
      [
        result(text, building, :restaurant_at, opts),
        result(text, street, :restaurant_at, opts)
      ]
    end)
  end

  defp standalone_postal_block_spans(text, opts) do
    @standalone_postal_block
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, building, street, suite, postal] ->
      [building, street, suite, postal]
      |> Enum.map(&result(text, &1, :standalone_postal_block, opts))
    end)
  end

  defp capture_spans(text, regex, pattern, opts) do
    regex
    |> Regex.scan(text, return: :index)
    |> Enum.map(fn [_full, capture] -> result(text, capture, pattern, opts) end)
  end

  defp contact_block_spans(text, opts) do
    for [_, capture] <- Regex.scan(@contact_org_block, text, return: :index),
        field <- Postal.contact_fields(text, capture) do
      text |> build_result(field.span, :contact_org_block, opts) |> Fields.attach(field)
    end
  end

  defp result(text, span, pattern, opts) do
    field = Postal.capture(text, span, :street_address)
    text |> build_result(field.span, pattern, opts) |> Fields.attach(field)
  end

  defp build_result(text, {start, byte_length}, pattern, opts) do
    %Result{
      entity: :street_address,
      start: start,
      end: start + byte_length,
      byte_start: start,
      byte_end: start + byte_length,
      score: 0.78,
      text: ResultText.maybe_materialize_slice(text, start, start + byte_length, opts),
      source_entity: "ADDRESS",
      recognizer: :address,
      metadata: %{pattern: pattern, context: :address}
    }
  end
end
