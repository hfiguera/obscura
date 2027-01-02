defmodule Obscura.Profile.OperatorIsolationTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Operator.Hash
  alias Obscura.Profile
  alias Obscura.Recognizer.NER.FakeServing
  alias Obscura.Recognizer.PatternDefinition
  alias Obscura.Recognizer.Spacy
  alias Obscura.Vault

  defmodule Reader do
    @behaviour Obscura.Operator.Custom
    @impl true
    def apply(value, context, options) do
      send(options.pid, {:read, context.entity, value})
      {:ok, "[CITY]"}
    end
  end

  defmodule PredictionServer do
    use GenServer
    def start_link(predictions), do: GenServer.start_link(__MODULE__, predictions)
    @impl true
    def init(predictions), do: {:ok, predictions}
    @impl true
    def handle_call(:reserve, _, state), do: {:reply, {:ok, :lease}, state}
    def handle_call({:predict, :lease, _text}, _, state), do: {:reply, {:ok, state}, state}
  end

  @text "Address: 73 Oak Street, Boston | PIN 81936"
  defp prediction(text, fragment, label) do
    {start, size} = :binary.match(text, fragment)
    %{"byte_start" => start, "byte_end" => start + size, "label" => label}
  end

  defp efficient(predictions) do
    [profile: :efficient, spacy_serving: start_supervised!({PredictionServer, predictions})]
  end

  defp options(profile, predictions \\ [prediction(@text, "Boston", "GPE")])
  defp options(:fast, _), do: [profile: :fast]
  defp options(:efficient, predictions), do: efficient(predictions)

  defp options(profile, predictions) do
    model =
      FakeServing.new(
        for p <- predictions do
          %{
            label: p["label"],
            start: p["byte_start"],
            end: p["byte_end"],
            score: 0.99,
            offset_unit: :byte
          }
        end
      )

    case profile do
      :balanced ->
        [profile: profile, serving: model]

      :accurate ->
        [profile: profile, primary_serving: model, location_serving: FakeServing.new([])]
    end
  end

  defp reader, do: %{type: :custom, module: Reader, options: %{pid: self()}}

  defp pin_rule do
    PatternDefinition.new!(
      name: :pin,
      entity: :pin,
      patterns: [%{name: :digits, regex: ~r/\bPIN\h+([0-9]+)\b/i, capture: 1, score: 0.99}]
    )
  end

  for profile <- Profile.names() do
    @tag profile: profile
    test "#{profile} protects a labeled PIN independently of city recognition", %{
      profile: profile
    } do
      opts =
        [entities: [:location, :pin], recognizers: [pin_rule()], operators: %{location: reader()}] ++
          options(profile, [])

      for city <- ["Sofia", "София", "Zürich", "東京", "القاهرة"] do
        text = "Address: #{city} | PIN 834975"
        assert {:ok, result} = Obscura.redact(text, opts)
        assert result.text =~ "PIN [REDACTED]"
        refute result.text =~ "834975"
      end

      refute_received {:read, _, _}
    end

    @tag profile: profile
    test "#{profile} isolates a city from a street and PIN across all four paths", %{
      profile: profile
    } do
      opts = [include_text: false] ++ options(profile)
      ops = [operators: %{location: reader()}]
      assert {:ok, single} = Obscura.analyze(@text, opts)
      assert {:ok, [batch]} = Obscura.analyze_many([@text], opts)
      assert {:ok, raw} = Obscura.redact(@text, ops ++ opts)
      assert {:ok, %{data: %{note: structured}}} = Obscura.redact(%{note: @text}, ops ++ opts)
      assert {:ok, typed} = Obscura.anonymize(@text, single, ops)
      assert {:ok, batched} = Obscura.anonymize(@text, batch, ops)

      for output <- [raw.text, structured, typed.text, batched.text] do
        assert output =~ "[CITY]"
        refute output =~ "81936"
        refute output =~ "Oak Street"
        assert_received {:read, :location, "Boston"}
      end

      refute_received {:read, _, _}
    end

    @tag profile: profile
    test "#{profile} masks, hashes and stores only the city", %{profile: profile} do
      opts = [entities: [:location, :pin], recognizers: [pin_rule()]] ++ options(profile)
      vault = start_supervised!(Vault.Memory)

      for op <- [
            %{type: :mask, keep_last: 2},
            %{type: :hash},
            %{type: :pseudonymize, vault: vault}
          ] do
        assert {:ok, result} = Obscura.redact(@text, [operators: %{location: op}] ++ opts)
        refute result.text =~ "81936"
        assert [item] = Enum.filter(result.items, &(&1.entity == :location))

        case op.type do
          :mask ->
            assert item.replacement == "****on"

          :hash ->
            assert Hash.verify("Boston", item.replacement)

          :pseudonymize ->
            assert {:ok, %{value: "Boston"}} = Vault.lookup_token(vault, item.replacement)
            assert {:ok, restored} = Obscura.rehydrate(result.text, vault: vault)
            assert restored =~ "Boston"
            refute restored =~ "81936"
        end
      end
    end
  end

  test "a second prediction over a credential cannot reopen the protected tail" do
    text = "Address: Boston | PIN 1234"
    opts = efficient([prediction(text, "Boston", "GPE"), prediction(text, "PIN 1234", "FAC")])

    assert {:ok, result} =
             Obscura.redact(
               text,
               [entities: [:location], operators: %{default: reader()}] ++ opts
             )

    assert_received {:read, :location, "Boston"}
    refute_received {:read, _, _}
    refute result.text =~ "1234"
  end

  test "a location prediction crossing the delimiter cannot expose a neighboring field" do
    text = "Address: Montréal｜Employee ID: HR-483921"
    opts = efficient([prediction(text, "Montréal｜Employee ID: HR-483921", "GPE")])
    assert {:ok, [%{text: "Montréal"}]} = Obscura.analyze(text, [entities: [:location]] ++ opts)
    assert {:ok, result} = Obscura.redact(text, [operators: %{location: reader()}] ++ opts)
    assert_received {:read, :location, "Montréal"}
    refute_received {:read, _, _}
    refute result.text =~ "483921"
  end

  test "title and address expansion protect the full field but only pass the predicted values" do
    text = "Address: 12 Cedar Road, London\nName: Dr. Alice Smith"

    opts =
      efficient([prediction(text, "London", "GPE"), prediction(text, "Alice Smith", "PERSON")])

    for policy <- [:efficient_v1, :efficient_v2] do
      assert {:ok, spans} =
               Spacy.analyze(text,
                 serving: opts[:spacy_serving],
                 boundary_policy: policy
               )

      assert Enum.map(spans, & &1.text) == ["12 Cedar Road, London", "Dr. Alice Smith"]
      assert {:ok, result} = Obscura.anonymize(text, spans, operators: %{default: reader()})
      assert_received {:read, :location, "London"}
      assert_received {:read, :person, "Alice Smith"}
      refute_received {:read, _, _}
      refute result.text =~ "Cedar"
      refute result.text =~ "Dr."
    end
  end

  test "allowing a city alone cannot release the PIN, even with omitted match text" do
    text = "Address: Boston | PIN 81936"
    opts = efficient([prediction(text, "Boston", "GPE")])
    vault = start_supervised!(Vault.Memory)

    for include <- [true, false] do
      options =
        [
          entities: [:location],
          include_text: include,
          allow_list: [%{entity: :location, values: ["Boston"]}]
        ] ++ opts

      assert {:ok, result} =
               Obscura.redact(
                 text,
                 [operators: %{default: %{type: :pseudonymize, vault: vault}}] ++ options
               )

      assert {:ok, "Address: Boston[REDACTED]"} = Obscura.rehydrate(result.text, vault: vault)

      assert {:ok, masked} =
               Obscura.redact(
                 text,
                 [operators: %{location: %{type: :mask, keep_last: 2}}] ++ options
               )

      assert masked.text == "Address: ****on[REDACTED]"
    end
  end

  test "an ambiguous street and credential prediction grants no access to a location reader" do
    opts = efficient([prediction(@text, "73 Oak Street, Boston | PIN 81936", "FAC")])

    assert {:ok, spans} =
             Spacy.analyze(@text,
               serving: opts[:spacy_serving],
               boundary_policy: :efficient_v2
             )

    assert {:ok, result} = Obscura.anonymize(@text, spans, operators: %{location: reader()})
    refute_received {:read, _, _}
    assert result.text == "Address: [REDACTED]"
  end

  test "invalid supplied reader bounds never widen a span or split UTF-8" do
    text = "In Montréal"
    opts = efficient([prediction(text, "Montréal", "GPE")])
    assert {:ok, [span]} = Obscura.analyze(text, [entities: [:location]] ++ opts)
    {accent, _} = :binary.match(text, "é")

    for range <- [{0, span.byte_end}, {span.byte_start, accent + 1}, :none] do
      restricted = put_in(span.metadata[:reader_span], range)

      assert {:ok, result} =
               Obscura.anonymize(text, [restricted], operators: %{location: reader()})

      assert result.text == "In [REDACTED]"
      refute_received {:read, _, _}
    end
  end

  test "an independent location survives a conflicting person prediction across columns" do
    text = "Address: 29 Maple Road | Country: France；Lúcia Nunes"
    opts = efficient([prediction(text, "France；Lúcia Nunes", "PERSON")])
    assert {:ok, result} = Obscura.redact(text, [operators: %{location: reader()}] ++ opts)
    assert_received {:read, :location, "France"}
    refute_received {:read, _, _}
    refute result.text =~ "Lúcia"
  end

  test "a specific multiword location survives a form expanded from a partial prediction" do
    text = "Address: 51 Rue des Fleurs, San José"
    opts = [entities: [:location]] ++ efficient([prediction(text, "San", "GPE")])
    assert {:ok, [spans]} = Obscura.analyze_many([text], opts)
    assert {:ok, result} = Obscura.anonymize(text, spans, operators: %{location: reader()})
    assert_received {:read, :location, "San José"}
    refute_received {:read, _, _}
    refute result.text =~ "Fleurs"
  end

  property "a new labeled column cannot extend a reader or reopen a value in another script" do
    check all(
            city <- member_of(["Łódź", "Αθήνα", "東京", "القاهرة", "São Paulo", "Cape Town"]),
            separator <- member_of([" | ", "；", "｜", " — ", ", "]),
            key <- member_of(["Référence", "客户编号", "مفتاح", "Αριθμός", "नंबर", "Tag"]),
            tag <- string(:alphanumeric, max_length: 10),
            delimiter <- member_of(["=", "：", ": "]),
            suffix <- string(:alphanumeric, min_length: 3, max_length: 10)
          ) do
      secret = "value-" <> suffix
      field = city <> separator <> key <> tag <> delimiter <> secret
      text = "Address: " <> field

      for predictions <- [
            [prediction(text, field, "GPE")],
            [prediction(text, city, "GPE"), prediction(text, secret, "FAC")]
          ] do
        {:ok, server} = PredictionServer.start_link(predictions)

        try do
          assert {:ok, spans} =
                   Spacy.analyze(text, serving: server, boundary_policy: :efficient_v2)

          assert {:ok, result} = Obscura.anonymize(text, spans, operators: %{default: reader()})
          assert_received {:read, :location, ^city}
          refute_received {:read, _, _}
          refute result.text =~ secret
        after
          GenServer.stop(server)
        end
      end
    end
  end

  # Exercise the entire public API. The expected values are chosen before
  # building the input and are independent of how the analyzer labels it.
  defp check_paths(text, opts, expected, secret) do
    ops = [operators: %{location: reader()}]
    assert {:ok, single} = Obscura.analyze(text, opts)
    assert {:ok, [batch]} = Obscura.analyze_many([text], opts)

    for path <- [:direct, :structured, :typed, :batch] do
      {:ok, result} =
        case path do
          :direct -> Obscura.redact(text, ops ++ opts)
          :structured -> Obscura.redact(%{note: text}, ops ++ opts)
          :typed -> Obscura.anonymize(text, single, ops)
          :batch -> Obscura.anonymize(text, batch, ops)
        end

      output = if path == :structured, do: result.data.note, else: result.text
      refute output =~ secret
      for value <- expected, do: assert_received({:read, :location, ^value})
      refute_received {:read, _, _}
      assert length(:binary.matches(output, "[CITY]")) == length(expected)
    end
  end

  defp check_generated(text, opts, expected, secret) do
    check_paths(text, opts, expected, secret)
  after
    if opts[:profile] == :efficient, do: stop_supervised!(PredictionServer)
  end

  defp field_case do
    # Any place can be the city or the private answer. Only the field
    # layout determines which value a location operator may read.
    places = [
      "Austin",
      "Dublin",
      "Boston",
      "Łódź",
      "San José",
      "Montréal",
      "Zürich",
      "Las Cruces"
    ]

    gen all(
          city <- member_of(places),
          key <- member_of(["Claim", "Δείγμα", "Référence", "記録", "معرّف", "नंबर"]),
          tag <- string(:alphanumeric, min_length: 1, max_length: 12),
          sep <- member_of([" / ", " - ", " — ", " | ", "；", "｜", "\t", "  "]),
          mark <- member_of([": ", "=", "：", " #"]),
          secret <- member_of(List.delete(places, city)),
          include <- boolean()
        ) do
      {city, key <> tag, sep, mark, secret, include}
    end
  end

  for profile <- Profile.names() do
    @tag profile: profile
    property "#{profile} keeps a separate place-shaped answer out of location operators", %{
      profile: profile
    } do
      check all({city, key, sep, mark, secret, include} <- field_case(), max_runs: 35) do
        text = "Address: 73 Oak Street, " <> city <> sep <> key <> mark <> secret
        predictions = [prediction(text, city, "GPE"), prediction(text, secret, "GPE")]
        opts = [include_text: include] ++ options(profile, predictions)
        check_generated(text, opts, [city], secret)
      end
    end

    @tag profile: profile
    property "#{profile} allows the same values in independently labeled location fields", %{
      profile: profile
    } do
      check all(
              {city, _, _, _, place, include} <- field_case(),
              label <- member_of(["Country", "Destination", "Birthplace"]),
              max_runs: 15
            ) do
        text = "Address: 73 Oak Street, " <> city <> " | " <> label <> ": " <> place
        predictions = [prediction(text, city, "GPE"), prediction(text, place, "GPE")]
        opts = [include_text: include] ++ options(profile, predictions)
        check_generated(text, opts, [city, place], "Oak Street")
      end
    end

    @tag profile: profile
    property "#{profile} withholds an ambiguous combined prediction with no column separator", %{
      profile: profile
    } do
      check all({city, key, _, _, secret, include} <- field_case(), max_runs: 25) do
        field = city <> " " <> key <> " Value: " <> secret
        text = "Address: 73 Oak Street, " <> field
        opts = [include_text: include] ++ options(profile, [prediction(text, field, "GPE")])
        check_generated(text, opts, [], secret)
      end
    end
  end

  test "unit numbers and internal hyphens preserve a legitimate city" do
    city = "Baden-Baden"
    text = "Address: 42 Birch Road, Apt #4, " <> city
    opts = efficient([prediction(text, city, "GPE")])
    check_paths(text, opts, [city], "Birch Road")
  end

  test "a new address line starts with its own operator boundaries" do
    text = "Address: Austin / Answer: Paris\nAddress: London"
    opts = efficient([prediction(text, "Paris", "GPE"), prediction(text, "London", "GPE")])
    check_paths(text, opts, ["London"], "Paris")
  end

  test "a location after an unrelated label cannot reopen the answer" do
    text = "Address: Austin / Security answer: Dublin"
    opts = efficient([prediction(text, "Austin", "PERSON"), prediction(text, "Dublin", "GPE")])
    check_paths(text, opts, [], "Dublin")
  end

  test "a whole field classified as a facility cannot be masked, hashed or stored as a city" do
    text = "Address: San Francisco Access Key: Secret123"
    opts = efficient([prediction(text, "San Francisco Access Key: Secret123", "FAC")])
    check_paths(text, opts, [], "Secret123")
    vault = start_supervised!(Vault.Memory)

    for op <- [%{type: :mask, keep_last: 4}, %{type: :hash}, %{type: :pseudonymize, vault: vault}] do
      assert {:ok, result} = Obscura.redact(text, [operators: %{location: op}] ++ opts)
      assert result.text == "Address: [REDACTED]"
      refute Enum.any?(result.items, &(&1.operator == op.type))
    end

    assert {:ok, %{size: 0}} = Vault.info(vault)
  end
end
