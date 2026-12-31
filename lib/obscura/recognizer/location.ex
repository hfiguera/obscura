defmodule Obscura.Recognizer.Location do
  @moduledoc """
  Context-limited deterministic location recognizer.

  It covers generated Presidio-Research location contexts such as address city
  lines and travel phrases. General geopolitical extraction remains a model task.
  """

  @behaviour Obscura.Recognizer

  alias Obscura.Analyzer.Result
  alias Obscura.Internal.ResultText
  alias Obscura.Recognizer.Cues
  alias Obscura.Recognizer.Deterministic
  alias Obscura.Recognizer.Fields
  alias Obscura.Recognizer.Postal
  alias Obscura.Recognizer.Postal.Components

  @billing_address ~r/billing address:\s+[^\n]+\n\s*\d+\s+.+? road\s+suite \d+\n\s*([^\n]+)\n\s*nan\n\s*\d{5}/iu
  @travel_destination ~r/\breturned to\s+([\p{Lu}][\p{L}'-]+)\s+by\b/u
  @lives_at_city ~r/\blives at\s+\d+\s+[^,\n]+,\s*([^\n,]+)/iu
  @prefixed_contact_block ~r/\A\?\?\?\s+[^\n]+\n\?\?\?\s+[^\n]+\n\?\?\?\s+\d+\s+.+?\n\?\?\?\s+(?:Apt\.|Suite)\s+\d+\n\?\?\?\s+([^\n]+)\n\?\?\?\s+([^\s]+)\s+\d{5}\s*\z/isu
  @postal_block ~r/\A[^\n]+\n\n\s*\d+\s+.+?\n\s*(?:apt\.|suite)\s+\d+\n\s*([^\n]+)\n\s+([^\s]+)\s+\d{5}/iu
  @where_location ~r/\bWhere:\s+([\p{Lu}][\p{L}'-]+)\b/u
  @year_in_location ~r/\b\d+(?:st|nd|rd|th)\s+year in\s+([\p{Lu}][\p{L}'-]+),/u
  @national_government ~r/\bthe\s+([a-z]+)\s+government\b/u
  @grew_up_in ~r/\bgrew up in\s+(.+?)\s*\./u
  @arrived_at_from ~r/\barrived at\s+([A-Z][\p{L}'-]+)\b.*?\bfrom\s+([A-Z][\p{L}'-]+)\b/u
  @moving_country ~r/\bthat\s+([A-Z][\p{L}'-]+)\s+is moving\b/u
  @company_in_location ~r/\bat\s+[A-Za-z][A-Za-z0-9&.-]*\s+in\s+([A-Z][A-Z]+),/u
  @university_of ~r/\bUniversity of\s+([A-Z][\p{L}'-]+(?:\s+[A-Z][\p{L}'-]+){0,3})\b/u
  @standalone_postal_block ~r/\A\d+\s+.+?\n\s*(?:Suite|Apt\.) \d+\n\s*([^\n]+)\n\s*([^\s]+)\s+\d{5}\s*\z/iu
  @moved_from ~r/\bWe moved here from\s+([A-Z][\p{L}'-]+)\b/u

  @impl true
  def name, do: :location

  @impl true
  def supported_entities, do: [:location]

  @impl true
  def entity, do: :location

  @impl true
  def analyze(text, opts) when is_binary(text) and is_list(opts) do
    if Deterministic.enabled?(opts, :location) do
      analyze_with_records(text, opts, Postal.records(text, opts))
    else
      []
    end
  end

  @doc false
  def analyze_with_records(text, opts, postal) do
    existing = detect(text, opts, postal)
    extra = Components.fill_gaps(postal.places, existing)
    existing ++ Enum.map(extra, &result(text, &1, :postal_locality, opts))
  end

  @postal_rules [
    {"billing address:", :billing},
    {:locality, :locality},
    {"returned to", :travel},
    {"lives at", :lives},
    {:block, :block},
    {"where:", :where},
    {"year in", :year},
    {"government", :government},
    {"grew up in", :grew_up},
    {"arrived at", :arrived},
    {"is moving", :moving},
    {:comma, :company},
    {"university of", :university},
    {:block, :standalone},
    {"we moved here from", :moved}
  ]

  @doc false
  def postal_rules, do: @postal_rules

  defp detect(text, opts, postal) do
    Cues.run(postal.cues, @postal_rules, fn
      :billing -> capture_results(text, @billing_address, :address_city, opts)
      :locality -> postal_results(text, opts, postal.inline)
      :travel -> capture_results(text, @travel_destination, :travel_destination, opts)
      :lives -> capture_results(text, @lives_at_city, :lives_at_city, opts)
      :block -> prefixed_contact_block_results(text, opts) ++ postal_block_results(text, opts)
      :where -> capture_results(text, @where_location, :where_location, opts)
      :year -> capture_results(text, @year_in_location, :year_in_location, opts)
      :government -> capture_results(text, @national_government, :national_government, opts)
      :grew_up -> capture_results(text, @grew_up_in, :grew_up_in, opts)
      :arrived -> arrived_at_from_results(text, opts)
      :moving -> capture_results(text, @moving_country, :moving_country, opts)
      :company -> capture_results(text, @company_in_location, :company_in_location, opts)
      :university -> capture_results(text, @university_of, :university_of, opts)
      :standalone -> standalone_postal_block_results(text, opts)
      :moved -> capture_results(text, @moved_from, :moved_from, opts)
    end)
  end

  defp postal_results(text, opts, records) do
    cities =
      for %{city: %{} = city} <- records,
          do: postal_result(text, city, :inline_address_city, opts)

    cities ++ Enum.map(Postal.locations(text), &postal_result(text, &1, :location_field, opts))
  end

  defp postal_result(text, field, pattern, opts) do
    text |> build_result(field.span, pattern, opts) |> Fields.attach(field)
  end

  defp prefixed_contact_block_results(text, opts) do
    @prefixed_contact_block
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, city, country] ->
      [
        result(text, city, :prefixed_contact_city, opts),
        result(text, country, :prefixed_contact_country, opts)
      ]
    end)
  end

  defp postal_block_results(text, opts) do
    @postal_block
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, city, country] ->
      [
        result(text, city, :postal_block_city, opts),
        result(text, country, :postal_block_country, opts)
      ]
    end)
  end

  defp arrived_at_from_results(text, opts) do
    @arrived_at_from
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, destination, origin] ->
      [
        result(text, destination, :arrived_at_destination, opts),
        result(text, origin, :arrived_from_origin, opts)
      ]
    end)
  end

  defp standalone_postal_block_results(text, opts) do
    @standalone_postal_block
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [_full, city, country] ->
      [
        result(text, city, :standalone_postal_city, opts),
        result(text, country, :standalone_postal_country, opts)
      ]
    end)
  end

  defp capture_results(text, regex, pattern, opts) do
    regex
    |> Regex.scan(text, return: :index)
    |> Enum.map(fn [_full, capture] -> result(text, capture, pattern, opts) end)
  end

  defp result(text, span, pattern, opts) do
    postal_result(text, Postal.capture(text, span, :location), pattern, opts)
  end

  defp build_result(text, {start, byte_length}, pattern, opts) do
    context = if pattern == :postal_locality, do: :postal, else: :generated_presidio_research

    %Result{
      entity: :location,
      start: start,
      end: start + byte_length,
      byte_start: start,
      byte_end: start + byte_length,
      score: 0.76,
      text: ResultText.maybe_materialize_slice(text, start, start + byte_length, opts),
      source_entity: "LOCATION",
      recognizer: :location,
      metadata: %{pattern: pattern, context: context}
    }
  end
end
