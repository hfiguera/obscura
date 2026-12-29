defmodule Obscura.Recognizer.URLCoverageTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Vault

  @opts [profile: :fast, entities: [:url], telemetry: false]

  defmodule Reader do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, _, _) do
      send(self(), {:url_read, value})
      {:ok, "[READ]"}
    end
  end

  property "the complete URL owns its UTF-8 byte range including port, query and fragment" do
    check all(
            scheme <- member_of(["http", "https", "ftp", "HTTPS", "FtP"]),
            host <-
              member_of([
                "docs.example.org",
                "server-2.test",
                "192.0.2.17",
                "[2001:db8::1]",
                "[::1]"
              ]),
            port <- integer(1..65_535),
            tail <-
              member_of([
                "",
                "/profile/Zoë",
                "?token=a%2Fb&n=7",
                "#section",
                "/a(b)/c?tags[]=one#two"
              ]),
            {left, right} <-
              member_of([
                {"(", ")."},
                {"“", "”"},
                {"[", "],"},
                {"", "."},
                {"<", ">"},
                {"**", "**."}
              ])
          ) do
      prefix = "📎 Résumé\r\n" <> left
      url = "#{scheme}://#{host}:#{port}#{tail}"
      assert_url(prefix, url, right <> " Next field")
    end
  end

  property "custom operators never receive adjacent fields or sentence delimiters" do
    check all(
            scheme <- member_of(["https", "ftp", "http"]),
            id <- integer(1..999_999),
            suffix <-
              member_of([
                ";Email:ivy@example.org",
                ",Phone:415-555-0198",
                "|PIN:9012",
                "\r\nPassword: secret",
                "\",\"key\":\"secret\"",
                ". Next"
              ])
          ) do
      url = "#{scheme}://example.org:8443/record/#{id}?a=b#part"
      opts = Keyword.put(@opts, :operators, %{url: %{type: :custom, module: Reader}})
      assert {:ok, result} = Obscura.redact("Link: " <> url <> suffix, opts)
      assert result.text == "Link: [READ]" <> suffix
      assert_received {:url_read, ^url}
      refute_received {:url_read, _}
    end
  end

  property "invalid hosts and ports cannot yield a truncated URL" do
    check all(
            octet <- integer(256..999),
            port <- integer(65_536..999_999)
          ) do
      for authority <- [
            "#{octet}.0.0.1",
            "127.1",
            "1.2.3.4.5",
            "a..test",
            "x-.test",
            "[2001:::1]",
            "[127.0.0.1]",
            "host.test:#{port}",
            "host.test:0",
            "host.test:12x",
            "host.test:abc",
            "host.test:80:90"
          ] do
        text = "https://#{authority}/path"
        assert {:ok, []} = Obscura.analyze(text, @opts)
        assert {:ok, %{text: ^text}} = Obscura.redact(text, @opts)
      end
    end
  end

  test "a sentence period does not invalidate a host or extend a path" do
    for url <- [
          "https://example.org",
          "ftp://example.org/file.txt",
          "http://192.0.2.12",
          "https://[2001:db8::1]",
          "https://example.org/a;token=abc",
          "https://example.org/part_(one_(two))",
          "https://example.org/?q=x,y&tags[]=a"
        ] do
      assert_url("See (", url, ").")
    end
  end

  test "links separated by punctuation are independent, even without whitespace" do
    urls = ["https://a.example/x", "ftp://b.example:2121/file", "http://192.0.2.9:8080/info"]
    text = Enum.join(urls, ",")
    assert {:ok, matches} = Obscura.analyze(text, @opts)
    assert Enum.map(matches, & &1.text) == urls
    assert {:ok, %{text: "[URL],[URL],[URL]"}} = Obscura.redact(text, @opts)
  end

  test "posted photo deduplication never drops the path or query" do
    prefix = "Just posted a photo "

    for url <- [
          "http://example.org/album?key=42",
          "http://example.org:8080/file",
          "ftp://example.org/"
        ] do
      input = prefix <> url
      assert {:ok, results} = Obscura.analyze(input, profile: :fast)
      assert Enum.any?(results, &(&1.entity == :url and &1.text == url))
      assert {:ok, result} = Obscura.redact(input, profile: :fast)
      assert result.text == prefix <> "[URL]"
    end
  end

  test "URL and email vaults keep separate values and leave punctuation intact" do
    {:ok, links} = Vault.Memory.start_link()
    {:ok, emails} = Vault.Memory.start_link()

    ops = %{
      url: %{type: :pseudonymize, vault: links},
      email: %{type: :pseudonymize, vault: emails}
    }

    url = "https://host.example:443/a(b)?ref=7#top"
    input = "See (#{url}). Email: ivy@example.org"
    assert {:ok, result} = Obscura.redact(input, profile: :fast, operators: ops)
    assert [link, email] = result.items
    assert {:ok, %{value: ^url}} = Vault.lookup_token(links, link.replacement)
    assert {:ok, %{value: "ivy@example.org"}} = Vault.lookup_token(emails, email.replacement)
    assert result.text == "See (#{link.replacement}). Email: #{email.replacement}"
  end

  test "an explicit IP deletion overrides the URL reader" do
    ops = %{url: %{type: :custom, module: Reader}, ip_address: %{type: :redact}}
    input = "http://192.0.2.9:8080/people"
    assert {:ok, result} = Obscura.redact(input, profile: :fast, operators: ops)

    assert Enum.map(result.items, &{&1.entity, &1.operator}) == [
             {:url, :replace},
             {:ip_address, :redact},
             {:url, :replace}
           ]

    assert result.text == "[REDACTED][REDACTED]"
    refute_received {:url_read, _}
  end

  defp assert_url(prefix, url, suffix) do
    input = prefix <> url <> suffix
    assert {:ok, [span]} = Obscura.analyze(input, @opts)
    assert span.text == url
    assert span.byte_start == byte_size(prefix)
    assert span.byte_end == byte_size(prefix <> url)
    assert {:ok, result} = Obscura.redact(input, Keyword.put(@opts, :include_text, false))
    assert result.text == prefix <> "[URL]" <> suffix
  end
end
