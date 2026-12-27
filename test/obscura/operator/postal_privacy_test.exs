defmodule Obscura.Operator.PostalPrivacyTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Obscura.Vault
  alias Obscura.Vault.Memory

  defmodule Probe do
    @behaviour Obscura.Operator.Custom

    @impl true
    def apply(value, _, opts) do
      send(opts.pid, {:read, value})
      {:ok, "[PRIVATE]"}
    end
  end

  setup do
    {:ok, address} = Memory.start_link()
    {:ok, fallback} = Memory.start_link()
    {:ok, address: address, fallback: fallback}
  end

  test "a comma before a line break still protects the city with or without the street rule" do
    for gap <- ["\n", "\r\n", " \r\n  "], city <- ["Denver", "New York"] do
      input = "Address: 123 Oak Street," <> gap <> city
      assert {:ok, result} = Obscura.redact(input, profile: :fast)
      refute result.text =~ city
      assert {:ok, [location]} = Obscura.analyze(input, profile: :fast, entities: [:location])
      assert location.text == city
      assert {:ok, %{data: %{note: safe}}} = Obscura.redact(%{note: input}, profile: :fast)
      assert safe == result.text
    end
  end

  test "an apartment number cannot let the fallback mask or callback read the city" do
    for tail <- ["Apt #4, Lima", "Suite #405, Rome", "Denver, Colorado"] do
      assert_masked("123 Oak Street, " <> tail, [])
    end
  end

  test "unit punctuation cannot authorize another mask, callback or vault", ctx do
    for unit <- ["Fl. 2", "Bldg. B", "Unit: 1", "Apt: 4", "P.O. Box 4", "Unit No. 6"] do
      address = "123 Oak Street, " <> unit <> ", Lima"
      assert_masked(address, [])
      assert_token(address, ctx, :vault, [])
      assert_no_fallback_token(address, ctx)
    end
  end

  defp assert_no_fallback_token(address, ctx) do
    ops = %{
      street_address: %{type: :mask, keep_last: 1},
      default: %{type: :pseudonymize, vault: ctx.fallback}
    }

    assert {:ok, result} = Obscura.redact("Address: " <> address, profile: :fast, operators: ops)
    assert {:ok, %{size: 0}} = Vault.info(ctx.fallback)
    refute result.text =~ "Lima"
  end

  test "wrapped city labels and ZIP annotations do not expose the locality" do
    for tail <- [
          "\n\nDenver",
          "\r\n\r\nDenver",
          "\nCity: Denver",
          "\nCity=Denver",
          "\nDenver (ZIP: 80202)",
          "\nDenver - ZIP: 80202",
          "\nDenver; CO 80202",
          "\nDenver | CO 80202",
          "\nLima; Peru"
        ] do
      input = "Address: 123 Oak Street," <> tail
      assert {:ok, result} = Obscura.redact(input, profile: :fast)
      assert {:ok, %{data: %{note: safe}}} = Obscura.redact(%{note: input}, profile: :fast)
      assert result.text == safe
      refute safe =~ ~r/Denver|80202|Lima|Peru/
    end
  end

  test "a wrapped unit does not shorten an existing multiline address", ctx do
    for unit <- ["Suite B", "Apt A", "Suite #405"], gap <- ["\n", ",\n", ",\r\n"] do
      address = "123 Oak Street,\n" <> unit <> gap <> "Denver, CO 80202"

      assert {:ok, %{text: "Address: [REDACTED]"}} =
               Obscura.redact("Address: " <> address, profile: :fast)

      assert_token(address, ctx, :vault, [])
    end
  end

  property "blank lines and city or ZIP labels keep the full postal continuation covered" do
    check all(
            newline <- member_of(["\n", "\r\n"]),
            count <- integer(1..4),
            indent <- member_of(["", "  ", "\t"]),
            label <- member_of(["", "City: ", "CITY=", "city : "]),
            city <- member_of(["Denver", "Lima", "New York", "San José"]),
            zip <- member_of(["", " (ZIP: 80202)", " - ZIP: 80202", " ZIP Code=80202-1234"])
          ) do
      gap = String.duplicate(newline <> indent, count)
      text = "Address: 123 Oak Street," <> gap <> label <> city <> zip
      assert {:ok, result} = Obscura.redact(text, profile: :fast)
      assert result.text == "Address: [REDACTED]"
      assert {:ok, [location]} = Obscura.analyze(text, profile: :fast, entities: [:location])
      assert location.text == city
    end
  end

  test "state and ZIP remain in the address vault and distinguish tokens", ctx do
    for default <- [:fallback, :vault] do
      tokens =
        for tail <- ["Denver, CO 80202", "Denver, CO 80203", "Seattle WA 98101"] do
          assert_token("123 Oak Street, " <> tail, ctx, default, [])
        end

      assert MapSet.size(MapSet.new(tokens)) == 3
    end
  end

  defp addresses do
    gen all(
          street <- member_of(["123 Oak Street", "12 Main Rd.", "45 Elm Avenue"]),
          unit <-
            member_of([
              "",
              ", Apt #4",
              ", Suite #405",
              " Ste. 5B",
              ", Unit 10",
              ", #203",
              ", Fl. 2",
              ", Unit: 1",
              ", Bldg. B",
              ", Unit No. 6",
              ",\nSuite B",
              ",\r\nApt #405"
            ]),
          gap <- member_of([", ", ",\n", ",\r\n  ", ",\n  \n", ",\r\n\r\nCity: ", ",\nCity="]),
          city <- member_of(["Lima", "New York", "St. Louis", "San José"]),
          state <- member_of(["", " NY", ", CO", ", New York"]),
          zip <- member_of(["", " 12345", " 12345-6789"])
        ) do
      street <> unit <> gap <> city <> state <> zip
    end
  end

  property "postal components stay under the address mask and in its vault across formats", ctx do
    check all(
            address <- addresses(),
            policy <-
              member_of([
                [],
                [conflict_strategy: :prefer_longer],
                [conflict_strategy: :prefer_higher_confidence]
              ])
          ) do
      assert_masked(address, policy)
      assert_token(address, ctx, :vault, policy)
    end
  end

  property "a separate field after the postal block still has its own protection", ctx do
    check all(address <- addresses(), separator <- member_of([" | ", "; ", ", "])) do
      prefix = "Address: " <> address <> separator <> "Birthplace: "
      ops = %{street_address: %{type: :pseudonymize, vault: ctx.address}}
      assert {:ok, result} = Obscura.redact(prefix <> "Toronto", profile: :fast, operators: ops)
      assert {:ok, restored} = Obscura.rehydrate(result.text, vault: ctx.address)
      assert restored == prefix <> "[REDACTED]"
    end
  end

  property "an uncertain unit cannot grant a fallback operator access to a city", ctx do
    check all(
            unit <-
              member_of([
                "Floor 2",
                "Building 2",
                "Apt 2/3",
                "Wing 4 west",
                "Wing: 2",
                "Level No. 5",
                "Bloc. C",
                "Level=4"
              ]),
            city <- member_of(["Lima", "Rome", "New York"]),
            outer <-
              member_of([
                %{type: :mask, keep_last: 1},
                %{type: :pseudonymize, vault: ctx.address}
              ]),
            fallback <-
              member_of([
                %{type: :mask, keep_last: 4},
                %{type: :custom, module: Probe, options: %{pid: self()}},
                %{type: :pseudonymize, vault: ctx.fallback}
              ])
          ) do
      text = "Address: 123 Oak Street, " <> unit <> ", " <> city
      :ok = Vault.clear(ctx.fallback)
      ops = %{street_address: outer, default: fallback}
      assert {:ok, result} = Obscura.redact(text, profile: :fast, operators: ops)
      assert String.ends_with?(result.text, "[REDACTED]")
      refute_received {:read, _}
      assert {:ok, %{size: 0}} = Vault.info(ctx.fallback)
      assert {:ok, restored} = Obscura.rehydrate(result.text, vault: ctx.address)
      refute restored =~ city
    end
  end

  defp assert_masked(address, policy) do
    for fallback <- [
          %{type: :mask, keep_last: 4},
          %{type: :custom, module: Probe, options: %{pid: self()}}
        ] do
      ops = %{street_address: %{type: :mask, keep_last: 1}, default: fallback}
      opts = [profile: :fast, operators: ops] ++ policy
      assert {:ok, result} = Obscura.redact("Address: " <> address, opts)
      refute_received {:read, _}

      assert result.text ==
               "Address: " <>
                 String.duplicate("*", String.length(address) - 1) <> String.last(address)
    end
  end

  defp assert_token(address, ctx, default, policy) do
    ops = %{street_address: %{type: :pseudonymize, vault: ctx.address}}

    ops =
      if default == :vault,
        do: Map.put(ops, :default, %{type: :pseudonymize, vault: ctx.fallback}),
        else: ops

    input = "Address: " <> address
    assert {:ok, result} = Obscura.redact(input, [profile: :fast, operators: ops] ++ policy)
    assert {:ok, %{size: 0}} = Vault.info(ctx.fallback)
    assert {:ok, ^input} = Obscura.rehydrate(result.text, vault: ctx.address)
    assert [%{entity: :street_address, replacement: token}] = result.items
    assert {:ok, %{value: ^address}} = Vault.lookup_token(ctx.address, token)
    token
  end
end
