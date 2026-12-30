defmodule Obscura.Phoenix.PlugTest do
  use ExUnit.Case, async: true

  alias Obscura.Phoenix.Plug, as: ObscuraPlug

  import Plug.Test

  test "assign mode stores redacted params without mutating original params" do
    conn =
      :post
      |> conn("/", %{email: "jane@example.com"})
      |> ObscuraPlug.call(fields: [:params], entities: [:email])

    assert conn.params["email"] == "jane@example.com"
    assert conn.assigns.obscura_redacted.params["email"] == "[EMAIL]"
  end

  test "replace mode replaces configured fields" do
    conn =
      :post
      |> conn("/", %{email: "jane@example.com"})
      |> ObscuraPlug.call(fields: [:params], mode: :replace, entities: [:email])

    assert conn.params["email"] == "[EMAIL]"
  end

  test "init normalizes integration defaults and direct calls remain compatible" do
    opts = ObscuraPlug.init(entities: [:email], telemetry: false)

    assert opts[:mode] == :assign_redacted
    assert opts[:fields] == [:params]
    assert opts[:assign] == :obscura_redacted
    assert opts[:telemetry] == false

    conn =
      :post
      |> conn("/", %{email: "jane@example.com"})
      |> ObscuraPlug.call(entities: [:email], telemetry: false)

    assert conn.assigns.obscura_redacted.params["email"] == "[EMAIL]"
  end

  test "init rejects invalid integration configuration before requests run" do
    invalid_options = [
      [mode: :typo],
      [fields: :params],
      [fields: [:unsupported]],
      [assign: "obscura_redacted"],
      [telemetry: :enabled]
    ]

    for opts <- invalid_options do
      assert_raise ArgumentError, ~r/invalid Obscura.Phoenix.Plug option/, fn ->
        ObscuraPlug.init(opts)
      end
    end
  end

  test "init removes duplicate fields while preserving their order" do
    opts = ObscuraPlug.init(fields: [:req_headers, :params, :req_headers])

    assert opts[:fields] == [:req_headers, :params]
  end

  test "init validates redaction configuration without running a request" do
    assert_raise ArgumentError,
                 "invalid Obscura.Phoenix.Plug option :redaction: contains invalid redaction options",
                 fn ->
                   ObscuraPlug.init(max_depth: -1)
                 end

    assert_raise ArgumentError,
                 "invalid Obscura.Phoenix.Plug option :redaction: contains invalid redaction options",
                 fn ->
                   ObscuraPlug.init(profile: :unknown_profile)
                 end
  end

  test "request headers use the same initialized redaction configuration" do
    conn =
      :get
      |> conn("/")
      |> Plug.Conn.put_req_header("x-contact", "jane@example.com")
      |> ObscuraPlug.call(fields: [:req_headers], entities: [:email])

    assert conn.req_headers == [{"x-contact", "jane@example.com"}]
    assert conn.assigns.obscura_redacted.req_headers["x-contact"] == "[EMAIL]"
  end

  test "masks credential headers and nested params in assign and replace modes" do
    headers =
      ~w(authorization proxy-authorization cookie set-cookie x-api-key x-auth-token x-csrf-token)

    request = conn(:post, "/", %{"account" => %{"refreshToken" => "opaque-marker"}})

    request = %{
      request
      | req_headers: [{"x-trace-id", "trace"} | Enum.map(headers, &{&1, "opaque-marker"})]
    }

    opts = [fields: [:params, :req_headers], entities: [:email]]
    assigned = ObscuraPlug.call(request, ObscuraPlug.init(opts))
    assert assigned.params == request.params
    assert assigned.req_headers == request.req_headers
    safe = assigned.assigns.obscura_redacted
    assert safe.params == %{"account" => %{"refreshToken" => "[REDACTED]"}}
    assert safe.req_headers["x-trace-id"] == "trace"
    for header <- headers, do: assert(safe.req_headers[header] == "[REDACTED]")

    replaced = ObscuraPlug.call(request, [mode: :replace] ++ opts)
    assert replaced.params == safe.params
    assert Map.new(replaced.req_headers) == safe.req_headers
    refute inspect(replaced.req_headers) =~ "opaque-marker"
  end

  test "mixed-case header names retain their spelling and exact overrides" do
    request = %{
      conn(:get, "/")
      | req_headers: [
          {"Cookie", "opaque-marker"},
          {"X-Api-Key", "opaque-marker"},
          {"x-api-key", "sample"}
        ]
    }

    conn =
      ObscuraPlug.call(request,
        fields: [:req_headers],
        field_policies: %{
          "Cookie" => :drop,
          "x-api-key" => {:replace, "custom"}
        }
      )

    assert conn.assigns.obscura_redacted.req_headers ==
             %{"X-Api-Key" => "[REDACTED]", "x-api-key" => "custom"}
  end

  test "active modes reject dry runs before assigning or replacing request data" do
    request = conn(:post, "/", %{email: "jane@example.com"})

    for mode <- [:assign_redacted, :replace] do
      opts = [mode: mode, fields: [:params, :req_headers], dry_run: true]
      assert_raise ArgumentError, ~r/option :dry_run/, fn -> ObscuraPlug.init(opts) end
      assert_raise ArgumentError, ~r/option :dry_run/, fn -> ObscuraPlug.call(request, opts) end

      initialized = ObscuraPlug.init(mode: mode, dry_run: false)

      assert_raise ArgumentError, ~r/option :dry_run/, fn ->
        ObscuraPlug.call(request, initialized ++ [dry_run: true])
      end
    end
  end

  test "explicit redaction protects both fields and disabled mode leaves the request alone" do
    request =
      :post
      |> conn("/", %{email: "jane@example.com"})
      |> Plug.Conn.put_req_header("x-contact", "jane@example.com")

    opts = ObscuraPlug.init(fields: [:params, :req_headers], dry_run: false, entities: [:email])

    assert %{params: %{"email" => "[EMAIL]"}, req_headers: %{"x-contact" => "[EMAIL]"}} =
             ObscuraPlug.call(request, opts).assigns.obscura_redacted

    assert ^request = ObscuraPlug.call(request, mode: :disabled, dry_run: true)
  end
end
