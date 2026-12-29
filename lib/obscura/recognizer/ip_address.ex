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
    explain? = Keyword.get(opts, :explain, false)

    Pattern.scan(text, @ipv4,
      entity: :ip_address,
      source_entity: "IP_ADDRESS",
      recognizer: :ip_address,
      pattern: :ipv4,
      score: 0.8,
      explain: explain?,
      include_text: Keyword.get(opts, :include_text, true),
      allow_list: Keyword.get(opts, :allow_list),
      validate: &validate/1
    ) ++
      Pattern.scan(text, @ipv6,
        entity: :ip_address,
        source_entity: "IP_ADDRESS",
        recognizer: :ip_address,
        pattern: :ipv6,
        score: 0.8,
        explain: explain?,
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
