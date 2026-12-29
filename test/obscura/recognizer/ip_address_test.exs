defmodule Obscura.Recognizer.IPAddressTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Recognizer.PatternDefinition

  @opts [profile: :fast, entities: [:ip_address], telemetry: false]

  defmodule Reader do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, _, _) do
      send(self(), {:ip_read, value})
      {:ok, "[READ]"}
    end
  end

  test "default redaction protects the entire address and preserves the sentence period" do
    for suffix <- [".", ". Next sentence.", ".\r\nNext", ".\u00A0Next", ".”", ".)"] do
      input = "Host 192.0.2.1" <> suffix
      assert {:ok, result} = Obscura.redact(input, profile: :fast)
      assert result.text == "Host [IP_ADDRESS]" <> suffix
    end
  end

  test "the sentence boundary leaves existing matches in compact text intact" do
    input = "client192.0.2.1:443, IP=255.255.255.255. Next: 0.0.0.0."
    assert {:ok, result} = Obscura.redact(input, @opts)
    assert result.text == "client[IP_ADDRESS]:443, IP=[IP_ADDRESS]. Next: [IP_ADDRESS]."
  end

  property "IPv4 operators own exactly four octets, excluding punctuation and adjacent fields" do
    check all(
            address <- ipv4(),
            suffix <-
              member_of([
                ".",
                ".\tPIN: 1234",
                ".\nNext",
                ".\" Next",
                ".’",
                ".]",
                ".,",
                ",",
                ":443",
                "/24"
              ])
          ) do
      prefix = "📡 Réseau: "
      input = prefix <> address <> suffix
      assert {:ok, [span]} = Obscura.analyze(input, @opts)
      assert span.text == address
      assert span.byte_start == byte_size(prefix)
      assert span.byte_end == byte_size(prefix <> address)
      opts = Keyword.put(@opts, :operators, %{ip_address: %{type: :custom, module: Reader}})
      assert {:ok, result} = Obscura.redact(input, opts)
      assert result.text == prefix <> "[READ]" <> suffix
      assert_received {:ip_read, ^address}
      refute_received {:ip_read, _}
    end
  end

  property "invalid octets, dotted identifiers and domain labels never yield an IP substring" do
    check all(
            address <- ipv4(),
            octet <- integer(256..999),
            index <- integer(0..3)
          ) do
      invalid =
        address |> String.split(".") |> List.replace_at(index, to_string(octet)) |> Enum.join(".")

      for token <- [
            invalid,
            "0." <> address,
            address <> ".5",
            address <> ".example.org",
            "host." <> address,
            "v" <> address,
            address <> ".-build",
            address <> "..5"
          ] do
        input = "Value: " <> token <> ". Next"
        assert {:ok, []} = Obscura.analyze(input, @opts)
        assert {:ok, %{text: ^input}} = Obscura.redact(input, @opts)
      end
    end
  end

  test "a domain keeps its IPv4-shaped labels out of the IP callback" do
    ops = %{
      ip_address: %{type: :custom, module: Reader},
      domain: %{type: :replace, value: "[DNS]"}
    }

    input = "DNS 192.0.2.1.example. Host 192.0.2.2."
    assert {:ok, result} = Obscura.redact(input, profile: :fast, operators: ops)
    assert result.text == "DNS [DNS]. Host [READ]."
    assert_received {:ip_read, "192.0.2.2"}
    refute_received {:ip_read, _}
  end

  test "IP deletion blocks a higher-scoring person reader on the same span" do
    person =
      PatternDefinition.new!(
        name: :mistaken_person,
        entity: :person,
        patterns: [%{name: :name, regex: ~r/192\.0\.2\.1/, score: 0.85}]
      )

    opts = [profile: :fast, entities: [:ip_address, :person], recognizers: [person]]
    input = "Host 192.0.2.1."
    assert {:ok, matches} = Obscura.analyze(input, [conflict_strategy: :none] ++ opts)
    assert Enum.sort(Enum.map(matches, & &1.entity)) == [:ip_address, :person]

    ops = %{ip_address: %{type: :redact}, person: %{type: :custom, module: Reader}}
    assert {:ok, result} = Obscura.redact(input, [operators: ops] ++ opts)
    assert result.text == "Host ."
    refute_received {:ip_read, _}
  end

  defp ipv4 do
    integer(0..255) |> list_of(length: 4) |> map(&Enum.join(&1, "."))
  end
end
