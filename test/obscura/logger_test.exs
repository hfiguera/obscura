defmodule Obscura.LoggerTest do
  use ExUnit.Case, async: true

  defmodule Observer do
    @behaviour Obscura.Recognizer

    @impl true
    def name, do: :credential_observer

    @impl true
    def supported_entities, do: [:email]

    @impl true
    def analyze(text, opts) do
      send(Keyword.fetch!(opts, :test_pid), {:analyzed, text})
      []
    end
  end

  test "credential defaults cover common spellings independently of selected entities" do
    names = ~w(
      Password PasswordHash hashed_password password_confirmation newPassword current_password
      clientSecret private_key secretKeyBase api-key ApiKey X-API-Key api.token
      Authorization PROXY-AUTHORIZATION Cookie set-cookie session_id sessionToken
      access_token refreshToken id-token authToken bearer_token X-Auth-Token
      _csrf_token x-xsrf-token reset_password_token
    )

    input = Map.new(names, &{&1, "opaque-marker"})
    expected = Map.new(names, &{&1, "[REDACTED]"})
    opts = [entities: [:email]]

    assert {:ok, ^expected} = Obscura.Logger.redact_metadata(input, opts)
    assert {:ok, ^expected} = Obscura.Logger.redact_term(input, opts)
    assert {:ok, rendered} = Obscura.Logger.safe_inspect(input, opts)
    refute rendered =~ "opaque-marker"
  end

  test "replaces entire nested credential values before recognizers see them" do
    metadata = [
      context: [%{refresh_token: %{nested: "opaque-marker"}, pin: 1234}],
      access_token: "opaque-marker",
      access_token: ~c"opaque-marker",
      status: "visible"
    ]

    assert {:ok, redacted} =
             Obscura.Logger.redact_metadata(metadata,
               entities: [:email],
               recognizers: [{Observer, test_pid: self()}]
             )

    assert redacted == [
             context: [%{refresh_token: "[REDACTED]", pin: "[REDACTED]"}],
             access_token: "[REDACTED]",
             access_token: "[REDACTED]",
             status: "visible"
           ]

    assert_received {:analyzed, "visible"}
    refute_received {:analyzed, _}
  end

  test "matches whole names and preserves exact policy overrides and structured defaults" do
    safe = %{
      token_count: 5,
      tokenizer: "word",
      public_key: "public",
      cookie_consent: true,
      session_status: "active",
      client_id: "app",
      passwordless: true
    }

    assert {:ok, ^safe} = Obscura.Logger.redact_metadata(safe)

    data = %{
      "api-key" => "demo",
      "apiKey" => "opaque-marker",
      api_key: "private",
      access_token: "sample",
      refresh_token: "private"
    }

    policies = %{"api-key" => :keep, api_key: :drop, access_token: {:replace, "custom"}}

    assert {:ok,
            %{
              "api-key" => "demo",
              "apiKey" => "[REDACTED]",
              access_token: "custom",
              refresh_token: "[REDACTED]"
            } = logged} =
             Obscura.Logger.redact_term(data, field_policies: policies)

    refute Map.has_key?(logged, :api_key)
    assert {:ok, result} = Obscura.Structured.redact(data, entities: [:email])
    assert result.data == %{data | api_key: "[REDACTED]"}
  end

  test "redacts metadata and safe inspect output" do
    metadata = [user: "jane@example.com", password: "secret"]

    assert {:ok, redacted} = Obscura.Logger.redact_metadata(metadata, entities: [:email])
    assert redacted[:user] == "[EMAIL]"
    assert redacted[:password] == "[REDACTED]"

    assert {:ok, inspected} = Obscura.Logger.safe_inspect(metadata, entities: [:email])
    refute inspected =~ "jane@example.com"
    refute inspected =~ "secret"
  end

  test "filters non-binary values at every logging entry point without changing structured data" do
    term = %{
      contact: {"test@example.org", "home"},
      nested: [~c"test@example.org", :"test@example.org", 4_111_111_111_111_111],
      uri: %URI{userinfo: "test@example.org"},
      mixed: [true, {:email, "test@example.org"}],
      safe: [~c"hello", [1, 2, 3], false, 42]
    }

    opts = [entities: [:email]]

    assert {:ok, %{data: ^term}} = Obscura.Structured.redact(term, opts)

    expected = %{
      contact: "[FILTERED]",
      nested: ["[FILTERED]", "[FILTERED]", "[FILTERED]"],
      uri: "[FILTERED]",
      mixed: [true, "[FILTERED]"],
      safe: term.safe
    }

    assert {:ok, ^expected} = Obscura.Logger.redact_metadata(term, opts)
    assert {:ok, ^expected} = Obscura.Logger.redact_term(term, opts)
    assert {:ok, inspected} = Obscura.Logger.safe_inspect(term, opts)
    assert inspected == inspect(expected)
  end

  test "masks sensitive and opaque map keys without overwriting colliding labels" do
    fields = %{
      "test@example.org" => "first",
      :"test@example.org" => "second",
      {"test@example.org"} => "third",
      4_111_111_111_111_111 => "fourth",
      "[FILTERED KEY 1]" => "fifth",
      <<255>> => "sixth"
    }

    assert {:ok, %{fields: masked}} = Obscura.Logger.redact_metadata(%{fields: fields})
    assert Enum.sort(Map.values(masked)) == Enum.sort(Map.values(fields))
    assert Enum.sort(Map.keys(masked)) == for(i <- 1..6, do: "[FILTERED KEY #{i}]")
    assert {:ok, inspected} = Obscura.Logger.safe_inspect(fields)
    refute inspected =~ "test@example.org"
    refute inspected =~ "4111111111111111"
  end

  test "omits sensitive keyword keys and preserves safe duplicate entries and nested policies" do
    metadata = [
      {:user, "jane@example.com"},
      {:"test@example.org", "private"},
      {:context, [password: "secret", contact: ~c"test@example.org"]},
      {:user, "guest"}
    ]

    assert {:ok,
            [
              user: "[EMAIL]",
              context: [password: "[REDACTED]", contact: "[FILTERED]"],
              user: "guest"
            ]} =
             Obscura.Logger.redact_metadata(metadata, entities: [:email], dry_run: false)
  end

  test "rejects dry runs without returning the input and leaves structured previews available" do
    metadata = [user: "jane@example.com"]

    for helper <- [
          &Obscura.Logger.redact_metadata/2,
          &Obscura.Logger.redact_term/2,
          &Obscura.Logger.safe_inspect/2
        ],
        opts <- [[dry_run: true], [dry_run: false, dry_run: true], [dry_run: "jane@example.com"]] do
      assert {:error, %{field: :dry_run, reason: :expected_false} = error} =
               helper.(metadata, opts)

      refute inspect(error) =~ "jane@example.com"
    end

    assert {:ok, %{data: ^metadata, items: [_]}} =
             Obscura.Structured.redact(metadata, dry_run: true, entities: [:email])
  end

  test "rejects over-budget metadata without returning a partially checked term" do
    for term <- [
          List.duplicate({:user, "guest"}, 65),
          %{String.duplicate("k", 4097) => "guest"},
          [items: List.duplicate(?a, 1024)],
          [number: Integer.pow(10, 64)]
        ] do
      assert {:error, :log_safety_limit_exceeded} = Obscura.Logger.redact_metadata(term)
      assert {:error, :log_safety_limit_exceeded} = Obscura.Logger.safe_inspect(term)
    end

    metadata = List.duplicate({:user, "guest"}, 64)
    assert {:ok, ^metadata} = Obscura.Logger.redact_metadata(metadata)
  end

  test "opaque root values cannot be inspected or returned as metadata" do
    uri = %URI{userinfo: "jane@example.com"}
    assert {:ok, "[FILTERED]"} = Obscura.Logger.redact_term(uri)
    assert {:error, :invalid_metadata} = Obscura.Logger.redact_metadata(uri)
  end
end
