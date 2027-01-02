defmodule Obscura.StrictOptionsTest do
  use ExUnit.Case, async: true

  alias Mix.Tasks.Obscura.Redact
  alias Obscura.Analyzer
  alias Obscura.Anonymizer
  alias Obscura.ConfigurationError
  alias Obscura.Diagnostic
  alias Obscura.Internal.AdapterOptions
  alias Obscura.LLM
  alias Obscura.Logger
  alias Obscura.Phoenix.Plug
  alias Obscura.PrivacyFilter.Checkpoint.Setup
  alias Obscura.Profile
  alias Obscura.Recognizer.GLiNER.Native
  alias Obscura.Recognizer.GLiNER.Ortex
  alias Obscura.Recognizer.NER
  alias Obscura.Recognizer.NER.ModelRegistry
  alias Obscura.Recognizer.PatternDefinition
  alias Obscura.Rehydrator
  alias Obscura.Structured
  alias Obscura.Tiktoken.Encoding
  alias Obscura.Vault

  defmodule Detector do
    @behaviour Obscura.Language.Detector

    @impl true
    def detect(_text, _opts) do
      send(self(), :detected)
      {:ok, :en}
    end
  end

  defmodule Reader do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(_text, _context, options) do
      send(options.pid, :called)
      {:ok, "[SAFE]"}
    end
  end

  test "a misspelled policy never succeeds with the original value" do
    data = %{internal_ref: "ref_7xq"}

    assert {:error,
            %ConfigurationError{
              code: :unknown_option,
              option: :field_policy,
              suggestion: :field_policies
            } = error} =
             Obscura.redact(data, field_policy: %{internal_ref: {:replace, "secret"}})

    assert Exception.message(error) =~ ":field_policies"
    refute inspect(error) =~ "secret"
    refute inspect(error) =~ "ref_7xq"
    assert {:ok, %{data: result}} = Obscura.redact(data, field_policies: %{internal_ref: :drop})
    assert result == %{}
  end

  test "public boundaries validate raw keys and list shape even for empty inputs" do
    for call <- [
          &Obscura.analyze("", &1),
          &Obscura.analyze_many([], &1),
          &Analyzer.analyze("", &1),
          &Analyzer.analyze_many([], &1),
          &Obscura.redact("", &1),
          &Obscura.redact(%{}, &1),
          &Obscura.anonymize("", [], &1),
          &Anonymizer.anonymize("", [], &1),
          &Anonymizer.validate_options/1,
          &Structured.redact([], &1),
          &Structured.analyze(%{}, &1),
          &Obscura.Redactable.redact(%{}, &1),
          &Obscura.Redactable.redact(nil, &1),
          &Logger.safe_inspect(%{}, &1),
          &Logger.redact_metadata([], &1),
          &Logger.redact_term(nil, &1),
          &Obscura.rehydrate("", &1),
          &Obscura.rehydrate([], &1),
          &Rehydrator.rehydrate("", &1),
          &Rehydrator.Structured.rehydrate(%{}, &1),
          &LLM.redact_messages([], &1),
          &LLM.rehydrate_response("", &1),
          &LLM.rehydrate_messages([], &1)
        ] do
      assert {:error,
              %ConfigurationError{
                code: :unknown_option,
                option: :telemety,
                suggestion: :telemetry
              }} = call.(telemety: true)

      assert {:error, %ConfigurationError{code: :duplicate_option, option: :telemetry}} =
               call.(telemetry: false, telemetry: false)

      for malformed <- [["private"], [{"private", 1}], [{:telemetry, true} | :private]] do
        assert {:error, %ConfigurationError{code: :invalid_options} = error} = call.(malformed)
        refute inspect(error) =~ "private"
      end
    end
  end

  test "large adapter option lists still report the first invalid key" do
    keys = AdapterOptions.keys(:gliner_recognizer) |> Enum.uniq()
    opts = Enum.map(keys, &{&1, nil})
    first = hd(keys)

    assert :ok = AdapterOptions.validate(opts, :gliner_recognizer)

    assert {:error, %ConfigurationError{code: :duplicate_option, option: ^first}} =
             AdapterOptions.validate(
               opts ++ [{first, true}, {:unknown, nil}],
               :gliner_recognizer
             )
  end

  test "options are specific to each operation" do
    assert {:error, %ConfigurationError{option: :operators}} = Obscura.analyze("", operators: %{})

    assert {:error, %ConfigurationError{option: :entities}} =
             Obscura.anonymize("", [], entities: [])

    assert {:error, %ConfigurationError{option: :field_policies}} =
             Obscura.redact("", field_policies: %{})

    assert {:error, %ConfigurationError{option: :roles}} =
             LLM.rehydrate_messages([], roles: [:user])

    assert {:error, %ConfigurationError{option: :traverse_structs}} =
             Obscura.rehydrate("", traverse_structs: true)

    assert {:error, %ConfigurationError{code: :duplicate_option}} =
             Structured.analyze([], dry_run: true, dry_run: true)

    assert {:ok, %{data: [a: 1, a: 2]}} = Obscura.redact(a: 1, a: 2)
  end

  test "rejects bad values before processing an empty container or running a detector" do
    assert {:error, :invalid_score_threshold} = Obscura.redact(%{}, score_threshold: 1.5)
    assert {:error, {:invalid_boolean, :include_text}} = Obscura.analyze_many([], include_text: 1)
    assert {:error, :invalid_unknown_token_policy} = Obscura.rehydrate([], unknown: :ignore)
    assert {:error, :invalid_token_delimiter} = Obscura.rehydrate("", token_prefix: 1)
    assert {:error, %ConfigurationError{option: :roles}} = LLM.redact_messages([], roles: :all)

    assert {:error, %ConfigurationError{option: :create_vault}} =
             LLM.redact_messages([], create_vault: 1)

    assert {:error, %ConfigurationError{option: :label_mapp}} =
             Obscura.analyze("", ner: [label_mapp: :default])
  end

  test "invalid settings stop detection and custom operators before any input is read" do
    reader = %{type: :custom, module: Reader, options: %{pid: self()}}
    opts = [language_detector: Detector, detect_language: true, entities: [:email]]

    for bad <- [
          [operators: %{email: reader}, field_policy: %{}],
          [operators: %{email: reader}, entities: [:phone]],
          [operators: %{email: %{type: :mask, typo: "private"}}]
        ] do
      assert {:error, _} = Obscura.redact("a@example.org", opts ++ bad)
      refute_received :detected
      refute_received :called
    end

    assert {:ok, %{text: "[SAFE]"}} =
             Obscura.redact("a@example.org", [operators: %{email: reader}] ++ opts)

    assert_received :detected
    assert_received :called
  end

  test "invalid LLM options do not start a linked vault" do
    before_links = Process.info(self(), :links)

    assert {:error, %ConfigurationError{option: :role}} =
             LLM.redact_messages([], vault: :memory, role: :user)

    assert {:error, %Anonymizer.Error{}} =
             LLM.redact_messages([],
               create_vault: true,
               operators: %{email: %{type: :mask, typo: 1}}
             )

    assert Process.info(self(), :links) == before_links
  end

  test "vault validation precedes calls, including a cache hit and destructive clear" do
    vault = start_supervised!(Vault.Memory)
    assert {:ok, token} = Vault.get_or_create(vault, :email, "a@example.org")

    for call <- [
          &Vault.lookup_token(vault, token, &1),
          &Vault.lookup_value(vault, :email, "a@example.org", &1),
          &Vault.clear(vault, &1),
          &Vault.get_or_create(vault, :email, "a@example.org", &1),
          &Vault.rehydrate(vault, token, &1)
        ] do
      assert {:error, %ConfigurationError{option: :toke_width}} = call.(toke_width: 2)
    end

    assert {:error, :invalid_token_width} =
             Vault.get_or_create(vault, :email, "a@example.org", token_width: 0)

    assert {:ok, %{use_count: 2}} = Vault.lookup_token(vault, token)

    assert {:ok, ["a@example.org"]} =
             Obscura.rehydrate([token], vault: vault, preserve_structs: false)
  end

  test "profiles retain diagnostic and boolean contracts without calling setup hooks" do
    opts = [dependency_checker: fn _ -> flunk("dependency check ran") end, backnd: "private"]

    assert {:error, %Diagnostic{metadata: %{option: :backnd, suggestion: :backend}}} =
             Profile.validate_runtime(:fast, opts)

    refute Profile.available?(:fast, opts)
    assert {:error, %Diagnostic{}, report} = Profile.preflight(:fast, opts)
    refute inspect(report) =~ "private"
    assert {:error, %Diagnostic{}} = Profile.prepare(:fast, opts)

    assert {:error, %Diagnostic{}} =
             Profile.Preparer.start_link(profile: :fast, prepare_options: opts)

    assert {:error, %ConfigurationError{option: :profle}} =
             Profile.Preparer.start_link(profle: :fast)
  end

  test "raising constructors and initialized Plug options reject typos" do
    assert_raise ArgumentError, ~r/field_policies/, fn -> Plug.init(field_policy: %{}) end

    assert_raise ArgumentError, ~r/duplicate option :mode/, fn ->
      Plug.init(mode: :disabled, mode: :replace)
    end

    assert_raise ArgumentError, ~r/unknown option/, fn ->
      Plug.call(%Elixir.Plug.Conn{}, Plug.init([]) ++ [field_policy: %{}])
    end

    assert_raise ArgumentError, ~r/unknown option/, fn -> PatternDefinition.new!(paterns: []) end

    assert_raise ArgumentError, ~r/unknown option/, fn ->
      Diagnostic.new(:unknown_profile, profle: :fast)
    end
  end

  test "child specs and existing strict startup APIs reject unsupported keys" do
    for module <- [
          Vault.Memory,
          Vault.ETS,
          Profile.Preparer,
          Obscura.Spacy.Serving,
          Obscura.Phoenix.Logger,
          Obscura.Phoenix.ChannelLogger,
          Obscura.Phoenix.SocketLogger
        ] do
      assert_raise ArgumentError, ~r/unknown option/, fn -> module.child_spec(namme: :private) end
      assert {:error, _} = module.start_link(namme: :private)
    end

    assert {:error, :unknown_stream_option} =
             Obscura.Stream.Rehydrator.new(vault: self(), vault: self())

    assert {:error, %ConfigurationError{option: :skip_protocol}} =
             Obscura.redact(%{}, skip_protocol: true)

    assert {:error, %ConfigurationError{option: :thresholds}} =
             Native.run_many(%Native{}, [], thresholds: 0.5)
  end

  test "CLI rejects duplicate flags and retains explicitly repeatable arguments" do
    assert_raise Mix.Error, ~r/duplicate option :profile/, fn ->
      Redact.run(["--profile", "fast", "--profile", "accurate"])
    end

    assert {[file: "a", file: "b"], [], []} =
             Obscura.CLI.parse(["--file", "a", "--file", "b"], strict: [file: :keep])
  end

  test "registered model policies remain valid for NER" do
    for model <- ModelRegistry.aliases() do
      assert {:ok, spec} = ModelRegistry.fetch(model)

      opts =
        Keyword.merge(spec.policy, label_map: spec.label_map, serving: NER.FakeServing.new([]))

      assert {:ok, []} = NER.analyze_many([], opts)
    end
  end

  test "experimental APIs reject mistakes before loading a model or accessing files" do
    for call <- [
          &NER.Serving.build/1,
          &NER.analyze_many([], &1),
          &Obscura.Spacy.Serving.build/1,
          &Ortex.build/1,
          &Native.build/1,
          &Obscura.PrivacyFilter.Serving.build/1,
          &Setup.plan/1,
          &Encoding.new/1
        ] do
      assert {:error, %ConfigurationError{code: :unknown_option}} = call.(unexpected: true)
    end
  end
end
