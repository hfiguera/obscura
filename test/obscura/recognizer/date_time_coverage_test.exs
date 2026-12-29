defmodule Obscura.Recognizer.DateTimeCoverageTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Vault

  @opts [profile: :fast, entities: [:date_time], telemetry: false]

  defmodule Reader do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, _, _) do
      send(self(), {:date_read, value})
      {:ok, "[READ]"}
    end
  end

  property "valid day-first and named dates keep their exact UTF-8 byte range" do
    check all(
            date <- calendar_date(),
            format <- member_of(["%d/%m/%Y", "%d-%m-%Y", "%B %d, %Y", "%d %b %Y", "%a, %d %b %Y"])
          ) do
      assert_span("Événement 📆 (", Calendar.strftime(date, format), "). Next")
    end
  end

  property "ISO timestamps keep seconds, fractions and offsets together" do
    check all(
            date <- calendar_date(),
            hour <- integer(0..23),
            minute <- integer(0..59),
            second <- integer(0..59),
            fraction <- member_of(["", ".001", ".123456"]),
            zone <- member_of(["", "Z", "-03:30", "+05:45", "+14:00"])
          ) do
      clock = Enum.map_join([hour, minute, second], ":", &pad/1)
      assert_span("📌 ", "#{date}T#{clock}#{fraction}#{zone}", ", PIN: 1234")
    end
  end

  property "invalid calendar dates never yield a shortened match" do
    check all(year <- integer(1900..2100), month <- integer(1..12)) do
      first = Date.new!(year, month, 1)
      day = Date.days_in_month(first) + 1
      name = Calendar.strftime(first, "%B")
      month = pad(month)

      for text <- [
            "#{day}/#{month}/#{year}",
            "#{day}-#{month}-#{year}",
            "#{name} #{day}, #{year}",
            "#{year}-#{month}-#{day}",
            "#{year}-#{month}-#{day}T12:30:00Z",
            "DOB: #{year}#{month}#{day}"
          ] do
        assert_unchanged(text)
      end
    end
  end

  property "short clocks and compact dates require evidence in the same field" do
    check all(date <- calendar_date(), hour <- integer(0..23), minute <- integer(0..59)) do
      compact = Calendar.strftime(date, "%Y%m%d")
      clock = "#{pad(hour)}:#{pad(minute)}"
      assert_span("DOB: ", compact, "; Status: open")
      assert_span("Time: ", clock, ".")
      assert_unchanged("Order ID: #{compact} | #{clock}")
      assert_unchanged("Date:\r\n#{compact} Time:\n#{clock}")
    end
  end

  property "callbacks receive the complete value without field labels or nearby identifiers" do
    check all(
            value <- member_of(["9:15 AM", "23:59", "08:15 - 10:45", "14:05:00+01:00"]),
            separator <- member_of([", ", ";", " | ", "\r\n"])
          ) do
      input = "Time: " <> value <> separator <> "Email: ivy@example.org"

      opts = [
        profile: :fast,
        entities: [:date_time, :email],
        operators: %{date_time: %{type: :custom, module: Reader}}
      ]

      assert {:ok, result} = Obscura.redact(input, opts)
      assert_received {:date_read, ^value}
      refute_received {:date_read, _}
      assert result.text == "Time: [READ]" <> separator <> "Email: [REDACTED]"
    end
  end

  test "time markers and ranges preserve surrounding sentence punctuation" do
    for value <- [
          "1:05 pm",
          "11:59 AM EST",
          "10:15p.m.",
          "14:00 UTC",
          "09:00–17:00",
          "08:00:01.123Z"
        ] do
      assert_span("(", value, ").")
    end

    assert_span("Meet at ", "13h45", " tomorrow")
    assert_span(~s({"time": "), "23:59:59", ~s("}))
    assert_span("Date of birth = ", "20000229", ".")
    assert_span("Time:", "9:45 AM", ".")
    assert_span("Logged ", "2024-02-29T23:59", ".")
    assert_span("Logged ", "2024-02-29t23:59:01z", ".")
  end

  test "ambiguous values, invalid times and protocol fields stay outside date operators" do
    for text <- [
          "In 2024 at 25:00",
          "time: 23:60",
          "time: 12:34:60",
          "13:40 PM",
          "00:05 AM",
          "time: 12:34:56:78:90:12",
          "version 1.2.34",
          "10.11.12.13",
          "Reference 12/34",
          "Order 20241228",
          "Tuesday, May 2025",
          "DOB 19000229",
          "29 Feb 1900",
          "2023-02-29T08:15:00Z",
          "2024-02-29T25:00",
          "2024-01-01T12:00+14:01",
          "Set-Cookie: theme=blue; Expires=Wed, 21 Oct 2015 07:28:00 GMT; Path=/"
        ] do
      assert_unchanged(text)
    end
  end

  test "a timestamp does not reach the neighboring phone vault" do
    {:ok, dates} = Vault.Memory.start_link()
    {:ok, phones} = Vault.Memory.start_link()

    ops = %{
      date_time: %{type: :pseudonymize, vault: dates},
      phone: %{type: :pseudonymize, vault: phones}
    }

    timestamp = "2024-02-29T09:15:03"
    phone = "+1 415-555-0198"
    input = "Call: #{timestamp} Phone: #{phone}"
    assert {:ok, result} = Obscura.redact(input, profile: :fast, operators: ops)
    assert [date_item, phone_item] = result.items
    assert {:ok, %{value: ^timestamp}} = Vault.lookup_token(dates, date_item.replacement)
    assert {:ok, %{value: ^phone}} = Vault.lookup_token(phones, phone_item.replacement)
    assert {:ok, %{text: text}} = Obscura.redact(input, profile: :fast, entities: [:phone])
    assert text == "Call: #{timestamp} Phone: [PHONE]"
  end

  defp calendar_date do
    map(integer(0..73_048), &Date.add(~D[1900-01-01], &1))
  end

  defp pad(n), do: String.pad_leading(Integer.to_string(n), 2, "0")

  defp assert_span(prefix, value, suffix) do
    input = prefix <> value <> suffix
    assert {:ok, [span]} = Obscura.analyze(input, @opts)
    assert span.text == value
    assert span.byte_start == byte_size(prefix)
    assert span.byte_end == byte_size(prefix <> value)
    assert {:ok, result} = Obscura.redact(input, Keyword.put(@opts, :include_text, false))
    assert result.text == prefix <> "[REDACTED]" <> suffix
  end

  defp assert_unchanged(text) do
    assert {:ok, []} = Obscura.analyze(text, @opts)
    assert {:ok, %{text: ^text}} = Obscura.redact(text, @opts)
  end
end
