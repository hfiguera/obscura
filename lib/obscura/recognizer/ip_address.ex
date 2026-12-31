defmodule Obscura.Recognizer.IPAddress do
  @moduledoc false
  @behaviour Obscura.Recognizer

  alias Obscura.Recognizer.Pattern

  @octets ~S"(?:[0-9]{1,3}\.){3}[0-9]{1,3}"
  # Keep existing matches. Only standalone addresses can take a sentence period,
  # and the period must not introduce another octet or domain label.
  @ipv4 ~r"""
  (?<![0-9.])#{@octets}(?![0-9.])
  |
  (?<![\w.])#{@octets}(?=\.(?:\z|[\s)\]}"'’”»,]))
  """xu
  @ipv6 ~r/(?<![0-9A-Fa-f:])(?:[0-9A-Fa-f]{0,4}:){1,7}[0-9A-Fa-f]{0,4}(?![0-9A-Fa-f:])/

  @impl true
  def name, do: :ip_address

  @impl true
  def supported_entities, do: [:ip_address]

  @impl true
  def entity, do: :ip_address

  @impl true
  def analyze(text, opts) do
    v4 = if three_dots?(text), do: scan(text, @ipv4, :ipv4, opts), else: []

    # Even compressed IPv6 has a pair of colons separated by 0..4 hex
    # digits. Leave validation of the whole candidate to :inet.
    if Regex.match?(~r/:[0-9A-Fa-f]{0,4}:/, text) do
      v4 ++ scan(text, @ipv6, :ipv6, opts)
    else
      v4
    end
  end

  defp three_dots?(text) do
    with {first, _} <- :binary.match(text, "."),
         {second, _} <- next_dot(text, first) do
      next_dot(text, second) != :nomatch
    else
      :nomatch -> false
    end
  end

  defp next_dot(text, index) do
    :binary.match(text, ".", scope: {index + 1, byte_size(text) - index - 1})
  end

  defp scan(text, regex, pattern, opts) do
    Pattern.scan(text, regex,
      entity: :ip_address,
      source_entity: "IP_ADDRESS",
      recognizer: :ip_address,
      pattern: pattern,
      score: 0.8,
      explain: Keyword.get(opts, :explain, false),
      include_text: Keyword.get(opts, :include_text, true),
      allow_list: Keyword.get(opts, :allow_list),
      validate: &validate/1
    )
  end

  defp validate(value) do
    value
    |> String.to_charlist()
    |> :inet.parse_address()
    |> case do
      {:ok, _address} -> {:ok, %{}}
      {:error, _reason} -> {:error, :invalid_ip_address}
    end
  end
end
