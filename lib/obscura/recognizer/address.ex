defmodule Obscura.Recognizer.Address do
  @moduledoc """
  Context-limited address recognizer for generated Presidio-Research address blocks.

  This recognizer intentionally handles only address-like spans found in explicit
  address contexts. It is a deterministic bridge, not a general postal parser.
  """

  @behaviour Obscura.Recognizer

  alias Obscura.Analyzer.Result
  alias Obscura.Internal.ResultText
  alias Obscura.Recognizer.Deterministic

  @billing_address ~r/billing address:\s+[^\n]+\n\s*(\d+)\s+(.+? road)\s+(suite \d+)\n\s*([^\n]+)\n\s*(nan)\n\s*(\d{5})/iu
  @billing_address_with ~r/billing address with\s+(.+?)\s+for this card:/isu
  @inline_address ~r/address:\s*(\d+)\s+(.+?)\s*,\s*([^\n,]+)\s*$/iu
  @lives_on_street ~r/\blives on\s+(.+?)\s+street\b/iu
  @lives_at_address ~r/\blives at\s+(\d+)\s+([^,\n]+),\s*([^\n,]+)/iu
  @zip_context ~r/\bZIP:\s*(\d{5})\b/u
  @street ~S"\d+\s+[^\n,]+?\b(?:street|st|road|rd|avenue|ave|lane|ln|drive|dr|boulevard|blvd|way|court|ct)\b"
  # Use the same locality grammar for a wrapped city and the boundary
  # used by the anonymizer. Never consume a following labeled field.
  @unit_label ~S"(?i:apt|suite|ste|unit|fl\b|bldg\b|p\.?o\.?\h+box)\.?"
  @unit "(?:(#{@unit_label})" <> ~S"\h*(?:(?i:no)\.?\h*)?[:=]?\h*#?|#)\h*[\p{L}\d-]+"
  @place ~S"(?:(?i:st|mt|ft)\.\h+)?[\p{L}'’-]+(?:\h+[\p{Lu}][\p{L}'’-]*){0,5}"
  @city_label ~S"(?:(?i:city)\h*[:=]\h*)?"
  @zip ~S"\d{5}(?:-\d{4})?\b"
  @zip_label ~S"(?:[-(]\h*)?(?i:zip(?:\h+code)?)\h*[:=]\h*"
  @not_label ~S"(?![\p{L}'’-]+\h*[:=])"
  @locality @city_label <>
              @not_label <>
              @place <>
              "(?:,\\h*#{@not_label}#{@place})?(?:\\h+(?:#{@zip_label})?#{@zip}\\)?)?"
  @wrapped_city ~r/\G\R\s*#{@locality}(?=\h*(?:[,|;]|\R|\z))/u
  @inline_continuation ~r/\G\h*,\h*\R\s*([^\r\n]+)/u
  @continuation ~r/\G\R\s*([^\r\n]+)/u
  @wrapped_separator ~r/\R[^\r\n|;]*?(\h*[|;])/u
  # A delimiter on the suite line can cut off an already matched postal line.
  @state_line ~S"[^\n,]+,\s*[A-Z]{2}\s+\d{5}(?:-\d{4})?"
  @following_fields ~r/\G(\h*[;|][^\r\n]*)(?:\R\s*(#{@state_line}))?/iu
  @field_label ~S"(?i:city|state|province|postal code|zip(?: code)?|country|birthplace|destination|where|contact|name|patient|passport|email|phone|dob)"
  @cell ~r/(?:\h*[|;]|\A)\h*(?:(#{@field_label})\h*[:=]\h*)?([^|;\s][^|;]*?)(?=\h*(?:[|;]|\z))/u
  @address_block @street <>
                   ~S"[^\n]*(?:\n\s*(?:apt\.?|suite|ste)\s*[^\n]+)?" <>
                   "(?:\\n\\s*#{@state_line})?"
  @labeled_address ~r/(?:^|\n)\s*(?:address|shipping address|billing address|mailing address):\s*(#{@address_block})/iu
  @contact_card_address ~r/(?:^|\n)\s*(?:name|full name):\s*[^\n]+\n\s*(?:email|phone|mobile|tel):\s*[^\n]+\n\s*address:\s*(#{@address_block})/iu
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
  @contact_org_block ~r/\A[^\n]+\n[^\n]+\n(.+?)(?=\n(?:Mobile:|Desk:|Fax:|\d|\+))/isu

  # The broad labeled match gives redaction a fallback for the whole line.
  # Only treat a location as a component within the street, unit and city.
  @separator ~S"(?:,|\R)\s*"
  @postal_prefix ~r/\A(?i:#{@street})\.?(?:(?:\h+|#{@separator})#{@unit})?(?:#{@separator}#{@locality})?/u

  # Only automatic redaction can extend coverage beyond a detection. A
  # delimited cell can be a region, name or identifier. Its bytes need
  # protection even when there is no evidence for an operator to own them.
  @doc false
  def wrapped_coverage(text, results) do
    results
    |> Enum.flat_map(&continuation_cells(&1, text))
    |> Enum.uniq()
    |> Enum.sort_by(& &1.byte_start)
  end

  # The inline rule can recognize a street with an unfamiliar suffix.
  defp continuation_cells(
         %{recognizer: :address, metadata: %{pattern: :inline_address}} = span,
         text
       ) do
    cells(text, span.byte_end, @inline_continuation)
  end

  defp continuation_cells(%{recognizer: :address, metadata: %{pattern: pattern}} = span, text)
       when pattern in [:labeled_address, :contact_card_address] do
    address = binary_part(text, span.byte_start, span.byte_end - span.byte_start)

    cond do
      String.ends_with?(String.trim_trailing(address), ",") ->
        cells(text, span.byte_end, @continuation)

      String.contains?(address, "\n") ->
        cells(text, span.byte_end, @following_fields)

      true ->
        []
    end
  end

  defp continuation_cells(_, _), do: []

  defp cells(text, offset, regex) do
    matches = Regex.run(regex, text, offset: offset, return: :index, capture: :all_but_first)

    Enum.flat_map(matches || [], fn {start, size} ->
      cell_ranges(binary_part(text, start, size), start)
    end)
  end

  defp cell_ranges(line, start) do
    # Cover the delimiter for an unlabelled region. Recognized labels
    # remain visible, including those preceding independent detections.
    for [{pos, _}, {label, _}, {value, length}] <- Regex.scan(@cell, line, return: :index) do
      first = if label < 0, do: pos, else: value
      %{byte_start: start + first, byte_end: start + value + length}
    end
  end

  @doc false
  def postal_parts(text, span) do
    address = binary_part(text, span.byte_start, span.byte_end - span.byte_start)

    case Regex.run(@postal_prefix, address, return: :index) do
      [{0, size}, {offset, length}] when offset >= 0 ->
        first = span.byte_start + offset
        {span.byte_start + size, {first, first + length}}

      [{0, size} | _] ->
        {span.byte_start + size, nil}

      nil ->
        {span.byte_start, nil}
    end
  end

  @impl true
  def name, do: :address

  @impl true
  def supported_entities, do: [:street_address]

  @impl true
  def entity, do: :street_address

  @impl true
  def analyze(text, opts) when is_binary(text) and is_list(opts) do
    if Deterministic.enabled?(opts, :street_address) do
      do_analyze(text, opts)
    else
      []
    end
  end

  defp do_analyze(text, opts) do
    billing_spans(text, opts) ++
      billing_address_with_spans(text, opts) ++
      inline_spans(text, opts) ++
      lives_on_street_spans(text, opts) ++
      lives_at_address_spans(text, opts) ++
      zip_context_spans(text, opts) ++
      labeled_spans(text, @labeled_address, :labeled_address, opts) ++
      labeled_spans(text, @contact_card_address, :contact_card_address, opts) ++
      prefixed_contact_block_spans(text, opts) ++
      postal_block_spans(text, opts) ++
      two_address_spans(text, opts) ++
      capture_spans(text, @promised_address, :promised_address, opts) ++
      capture_spans(text, @please_return, :please_return, opts) ++
      capture_spans(text, @bus_station_on, :bus_station_on, opts) ++
      lived_address_spans(text, opts) ++
      capture_spans(text, @address_question, :address_question, opts) ++
      restaurant_at_spans(text, opts) ++
      capture_spans(text, @restaurant_located_at, :restaurant_located_at, opts) ++
      standalone_postal_block_spans(text, opts) ++
      capture_spans(text, @change_address_to, :change_address_to, opts) ++
      capture_spans(text, @contact_org_block, :contact_org_block, opts)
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

  defp inline_spans(text, opts) do
    @inline_address
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, building, street, _city] ->
      [result(text, building, :inline_address, opts), result(text, street, :inline_address, opts)]
    end)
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

  defp labeled_spans(text, regex, pattern, opts) do
    regex
    |> Regex.scan(text, return: :index)
    |> Enum.map(fn [_full, address] ->
      result(text, extend_city(text, address), pattern, opts)
    end)
  end

  # Extend only after matching the full street and optional suite. A unit
  # such as "Suite B" can itself look like a city on the next line.
  defp extend_city(text, {start, size} = address) do
    line = binary_part(text, start, size)

    # A suite or a city ending in a state and ZIP may have already
    # matched the broad block. Apply the same boundary to those lines.
    case Regex.run(@wrapped_separator, line, return: :index) do
      [_, {stop, _}] ->
        {start, stop}

      nil ->
        with true <- String.ends_with?(String.trim_trailing(line), ","),
             [{_, extra}] <- Regex.run(@wrapped_city, text, offset: start + size, return: :index) do
          {start, size + extra}
        else
          _ -> address
        end
    end
  end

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

  defp result(text, {start, byte_length}, pattern, opts) do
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
