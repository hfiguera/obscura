defmodule Obscura.Recognizer.Postal.Street do
  @moduledoc false

  # This grammar can establish ownership of one street, one optional
  # unit and one optional locality. It never searches for the next field.
  # The record scanner supplies a bounded slice and handles all overflow.
  @suffix ~S"(?:street|st|road|rd|avenue|ave|lane|ln|drive|dr|boulevard|blvd|way|court|ct)"
  @unit_key ~S"(?:apt|suite|ste|unit|fl|bldg|p\.?o\.?\h+box)(?=\b|\d)"
  @international ~S"(?:[a-z]{1,2}\d[\da-z]{0,2}\h+[a-z\d]{3}|\d{4}\h+[a-z]{2})"
  @name ~S"[\p{L}\p{M}\d.'’\h-]{1,180}?"
  @street ~r/\A\d+\s++#{@name}\h+#{@suffix}\b\.?/iu
  @street_name ~r/\A(?:\d+\h+)?#{@name}\h+#{@suffix}\b\.?\z/iu
  @unit ~r/\G(?:(#{@unit_key})\.?\h*(?:no\.?)?\h*[:=]?\h*#?|#)\h*(?:\([\p{L}\d-]+\)|[\p{L}\d-]+)/iu
  @separator ~r/\G(?:\h*,\s*|\h*\R\s*)/u
  @space ~r/\G\h+/u
  @city ~r/\G(?:city|location)\h*[:=]\h*/iu
  @place ~r/\G(?![\p{L}'’-]+\h*[:=])(?:(?i:st|mt|ft)\.\h+)?[\p{L}'’-]+(?:\h+(?!(?i:zip(?:\h+code)?)\h*[:=])[\p{Lu}][\p{L}'’-]*\b){0,2}/u
  # A second arbitrary name after a city is ambiguous. Allow postal
  # abbreviations and the spelled-out US states in this position.
  @region ~r"""
  \G(?:[A-Z]{2}|(?i:
    Alabama|Alaska|Arizona|Arkansas|California|Colorado|Connecticut|Delaware|
    Florida|Georgia|Hawaii|Idaho|Illinois|Indiana|Iowa|Kansas|Kentucky|Louisiana|
    Maine|Maryland|Massachusetts|Michigan|Minnesota|Mississippi|Missouri|Montana|
    Nebraska|Nevada|New\h+(?:Hampshire|Jersey|Mexico|York)|North\h+(?:Carolina|Dakota)|
    Ohio|Oklahoma|Oregon|Pennsylvania|Rhode\h+Island|South\h+(?:Carolina|Dakota)|
    Tennessee|Texas|Utah|Vermont|Virginia|Washington|West\h+Virginia|Wisconsin|
    Wyoming|District\h+of\h+Columbia
  ))\b
  """ux
  @comma ~r/\G,\h*/u
  @zip ~r/\G\h+(?:(?:[-(]\h*)?zip(?:\h+code)?\h*[:=]\h*)?\(?(?:\d{5}(?:-\d{4})?|#{@international})\b\)?/iu

  def suffix, do: @suffix
  def unit_key, do: @unit_key
  def international, do: @international
  def name?(value), do: Regex.match?(@street_name, value)
  def unit_size(value), do: advance(value, 0, @unit)

  def parse(value) do
    case advance(value, 0, @street) do
      0 ->
        nil

      base ->
        {stop, label} = unit(value, base)
        city = advance(value, stop, @separator)
        last = if city > stop, do: locality(value, city), else: city
        last = if last > city, do: last, else: stop
        rest = binary_part(value, last, byte_size(value) - last)
        %{base: base, stop: last, label: label, complete?: String.trim(rest) in ["", ","]}
    end
  end

  defp unit(value, stop) do
    pos = max(advance(value, stop, @separator), advance(value, stop, @space))

    case Regex.run(@unit, value, offset: pos, return: :index) do
      [{_, size}, {at, _} = label] when at >= 0 -> {pos + size, label}
      [{_, size} | _] -> {pos + size, nil}
      nil -> {stop, nil}
    end
  end

  defp locality(value, pos) do
    start = advance(value, pos, @city)
    city = advance(value, start, @place)

    if city == start do
      pos
    else
      state = advance(value, city, @comma)
      region = if state > city, do: advance(value, state, @region), else: city
      advance(value, if(region > state, do: region, else: city), @zip)
    end
  end

  # Both postal parsers use anchored patterns. A miss leaves the cursor in place.
  def advance(value, offset, regex) do
    case Regex.run(regex, value, offset: offset, return: :index, capture: :first) do
      [{^offset, size}] -> offset + size
      nil -> offset
    end
  end
end
