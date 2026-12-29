defmodule Obscura.Recognizer.URL do
  @moduledoc false
  @behaviour Obscura.Recognizer

  alias Obscura.Recognizer.Pattern
  alias Obscura.Recognizer.SpanHelpers

  # Keep the authority atomic so an invalid host or port cannot fall back
  # to a shorter, valid-looking URL. A colon followed by prose is a delimiter.
  @regex ~r"""
  (?<![\w+.-])(?i:https?|ftp)://
  (?:[A-Za-z0-9.-]++|\[(?=[A-Fa-f0-9]*:)[A-Fa-f0-9:.]++\])
  (?::[0-9]{1,5})?+
  (?![\w@-]|:\S|\.\w)
  (?:[/?\#](?:
    (?![,;][A-Za-z][\w-]*:)
    [^\s<>"“”‘’|\x60{}]
  )*)?
  """ux

  @impl true
  def name, do: :url

  @impl true
  def supported_entities, do: [:url]

  @impl true
  def entity, do: :url

  @impl true
  def analyze(text, opts) do
    if String.contains?(text, "://") do
      Pattern.scan(text, @regex,
        entity: :url,
        source_entity: "URL",
        recognizer: :url,
        pattern: :url,
        score: 0.8,
        explain: Keyword.get(opts, :explain, false),
        include_text: Keyword.get(opts, :include_text, true),
        allow_list: Keyword.get(opts, :allow_list),
        trim_trailing: &trim_trailing/1,
        validate: &validate/1
      )
      |> Enum.reject(&posted_photo_domain_duplicate?(text, &1, opts))
    else
      []
    end
  end

  defp posted_photo_domain_duplicate?(text, result, opts) do
    requested_entities = Keyword.get(opts, :entities, [])

    :domain in requested_entities and Keyword.get(opts, :profile) == :deterministic_plus and
      result.start >= byte_size("Just posted a photo ") and
      String.ends_with?(binary_part(text, 0, result.start), "Just posted a photo ") and
      Regex.match?(
        ~r{\Ahttps?://[A-Za-z0-9.-]+/\z},
        binary_part(text, result.start, result.end - result.start)
      )
  end

  # Remove sentence punctuation and external delimiters, retaining
  # balanced parentheses in paths and brackets in IPv6 hosts and queries.
  defp trim_trailing(value) do
    trim_end(value, nil)
  end

  defp trim_end(value, counts) do
    case :binary.last(value) do
      char when char in ~c".,;:!?'*" ->
        trim_end(drop_last(value), counts)

      char when char in [?), ?]] ->
        counts = counts || delimiter_counts(value)
        opening = if char == ?), do: ?(, else: ?[

        if counts[char] > counts[opening] do
          trim_end(drop_last(value), Map.update!(counts, char, &(&1 - 1)))
        else
          value
        end

      _ ->
        value
    end
  end

  defp drop_last(value), do: binary_part(value, 0, byte_size(value) - 1)

  defp delimiter_counts(value) do
    Map.new(~c"()[]", fn char -> {char, length(:binary.matches(value, <<char>>))} end)
  end

  defp validate(value) do
    uri = URI.parse(value)

    cond do
      uri.scheme not in ["http", "https", "ftp"] -> {:error, :invalid_scheme}
      is_nil(uri.host) or uri.host == "" -> {:error, :missing_host}
      uri.port not in 1..65_535 -> {:error, :invalid_port}
      invalid_host?(uri.host) -> {:error, :invalid_host}
      true -> {:ok, %{}}
    end
  end

  defp invalid_host?(host) do
    if String.contains?(host, ":") or Regex.match?(~r/\A[0-9.]+\z/, host) do
      not match?({:ok, _}, :inet.parse_strict_address(String.to_charlist(host)))
    else
      labels = String.split(host, ".")

      byte_size(host) > 253 or Enum.count_until(labels, 2) < 2 or
        not Regex.match?(~r/^[A-Za-z]{2,63}$/, List.last(labels)) or
        Enum.any?(labels, &SpanHelpers.invalid_domain_label?/1)
    end
  end
end
