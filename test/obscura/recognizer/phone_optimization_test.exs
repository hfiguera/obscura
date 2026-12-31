defmodule Obscura.Recognizer.PhoneOptimizationTest do
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias ExPhoneNumber.Metadata
  alias Obscura.Recognizer.Phone
  alias Obscura.Recognizer.Phone.Candidates
  alias Obscura.Recognizer.Phone.Formats
  alias Obscura.Recognizer.Phone.Hybrid
  alias Obscura.Recognizer.Phone.RegionPlans

  @opts [profile: :deterministic_plus, requested_profile: :fast, explain: true]

  # Compare capture positions to independent scans, including two rules
  # starting at the same byte and repeated hits of a single rule.
  @patterns [
    separated: ~r/(?<!\d)\d{3}[-. ]\d{3}[-. ]\d{4}(?!\d)/,
    extension: ~r/(?<!\d)\d{3}[-. ]\d{3}[-. ]\d{4}x\d+(?!\d)/,
    spaced: ~r/(?<!\d)\d{2}\s\d{3}\s\d{2}\s\d{2}(?!\d)/
  ]
  @deterministic Candidates.compile(@patterns, :deterministic)
  @hybrid Candidates.compile(@patterns, :hybrid)

  test "deterministic mode omits regional captures and preserves rule priority" do
    for text <- [
          "📞 212-555-0198x123, 415.555.0123, 416-555-0192",
          "Call +44 7911 123456 or +358 50 123 4567 ext. 12",
          "Phone: 12 345 67 89 012 34 56; 555-0132 office",
          "٣202-555-0188; 12\t345\n67 89; 12 345 67 89",
          "No numbers here"
        ] do
      assert_capture_order(text)
    end
  end

  property "shared scan preserves independent rule order, overlaps and byte offsets" do
    check all(
            head <- member_of(["", "☎️ Call: ", "Zoë; ", "９", "٣", "tel: "]),
            number <-
              member_of([
                "202-555-0188",
                "202-555-0188x4",
                "202-555-0188 415-555-0123",
                "(415)555-0123",
                "1 (415) 555-0123",
                "+44 (0)20 7123 4567",
                "02079 460958",
                "4155550123",
                "(20) 123 456",
                "02 9374 4000",
                "12 345 678 9123",
                "+358 50 123 4567",
                "123-45-6789"
              ]),
            separator <- member_of([" ", "-", "\r\n", "\t", " ", "\v"]),
            tail <- member_of(["", " ext. 42", "X9", "x4789", "; 415-555-0123", " office", "💬"])
          ) do
      text = head <> String.replace(number, " ", separator) <> tail
      assert_equivalent(text)
    end
  end

  test "ineligible prefixes and same-start matches keep the original shorter candidates" do
    for text <- [
          "Call 800-555-0001x123; 212.555.0123",
          "Phone: +1 202-555-0110 ext. 98765432",
          "Invoice: 1 (415) 555-0123; Reach me at 02079 460958",
          "Call 412-555-0164-207-555-0123",
          "321 52 34 89, 555-0199 office",
          "📞 +44 7911 123456; 02079 460958 mobile"
        ],
        do: assert_equivalent(text)
  end

  test "all installed regional examples and prefix variants agree with the parser" do
    plans = RegionPlans.load()
    regions = Metadata.get_supported_regions()
    assert Enum.all?(regions, &Map.has_key?(plans, &1))

    for region <- regions do
      metadata = Metadata.get_for_region_code(region)

      for digits <- regional_inputs(metadata) do
        compare_validation(region, digits, plans)
      end
    end
  end

  test "shared codes, trunk prefixes, international access and unsupported origins" do
    plans = RegionPlans.load()
    assert RegionPlans.possible?(plans["US"], "4165550123")
    assert RegionPlans.possible?(plans["GB"], "02079460958")
    assert RegionPlans.possible?(plans["US"], "011442079460958")
    assert RegionPlans.possible?(nil, "02079460958")
    refute RegionPlans.possible?(plans["US"], "02079460958")

    for {number, region} <- [{"+80012345678", nil}, {"+390212345678", nil}, {"4165550123", "US"}] do
      {:ok, parsed} = ExPhoneNumber.parse(number, region)
      assert RegionPlans.valid?(parsed, nil) == ExPhoneNumber.is_valid_number?(parsed)
    end
  end

  defp regional_inputs(metadata) do
    prefixes = [
      "",
      metadata.national_prefix || "",
      Integer.to_string(metadata.country_code),
      "00",
      "0",
      "1"
    ]

    examples = for {_, %{example_number: n}} <- Map.from_struct(metadata), is_binary(n), do: n
    for number <- Enum.uniq(examples), prefix <- Enum.uniq(prefixes), do: prefix <> number
  end

  defp compare_validation(origin, digits, plans) do
    case ExPhoneNumber.parse(digits, origin) do
      {:ok, number} ->
        valid = ExPhoneNumber.is_valid_number?(number)
        destination = Metadata.get_region_code_for_number(number)
        assert RegionPlans.valid?(number, plans[destination]) == valid
        if valid, do: assert(RegionPlans.possible?(plans[origin], digits))

      {:error, _} ->
        :ok
    end
  end

  defp assert_equivalent(text) do
    assert_capture_order(text)
    deterministic = Phone.analyze(text, @opts)
    runs = Regex.scan(Hybrid.candidate(), text, return: :index)
    expected = Hybrid.extend(text, deterministic, @opts, runs)
    assert Phone.analyze(text, [phone_parser: :hybrid] ++ @opts) == expected
  end

  defp assert_capture_order(text) do
    rules =
      @patterns ++ [complete_phone: Formats.complete(true), local_phone: Formats.national(true)]

    expected =
      for {key, regex} <- rules,
          spans = Regex.scan(regex, text, return: :index),
          spans != [],
          do: {key, spans}

    regional = Regex.scan(Hybrid.candidate(), text, return: :index)
    assert {^expected, []} = Candidates.scan(text, @deterministic)
    assert {^expected, ^regional} = Candidates.scan(text, @hybrid)
  end
end
