defmodule Obscura.Structured.FieldPolicyTest do
  use ExUnit.Case, async: true

  alias Obscura.Anonymizer.Error
  alias Obscura.Structured
  alias Obscura.Vault.Memory

  defmodule Contact do
    @derive {Obscura.Redactable, fields: [pin: :drop, email: {:entity, :email}]}
    defstruct [:pin, :email, :extra]
  end

  defmodule Account do
    @derive {Obscura.Redactable, fields: [pin: :keep, contacts: :traverse]}
    defstruct [:pin, :contacts]
  end

  defmodule Invalid do
    @derive {Obscura.Redactable, fields: [password: :drpo]}
    defstruct [:password]
  end

  defmodule Credentials do
    @derive {Obscura.Redactable,
             fields: [
               pin: :drop,
               code: {:replace, "hidden"},
               note: {:operator, %{type: :redact}},
               details: :traverse
             ]}
    defstruct [:pin, :code, :note, :details]
  end

  defmodule Custom do
    defstruct [:pin]
  end

  defimpl Obscura.Redactable, for: Custom do
    def redact(_value, opts), do: {:ok, {:handled, Keyword.fetch!(opts, :path)}, []}
  end

  test "nested structs dispatch to custom implementations at the correct path" do
    input = %Account{contacts: [primary: %Custom{pin: "private"}]}
    assert {:ok, result} = Obscura.redact(input)
    assert result.data.contacts == [primary: {:handled, [:contacts, :primary]}]
  end

  test "an unchanged derived child is not processed again with the parent's options" do
    child = %Account{pin: "public"}
    input = %Account{contacts: child}
    assert {:ok, result} = Obscura.redact(input, field_policies: %{pin: :drop})
    assert result.data == input
    assert result.items == []
  end

  test "each derived struct enforces its own fields with full paths through maps and lists" do
    contact = %Contact{pin: "private", email: "a@example.org", extra: %{code: 123}}
    input = %{users: [%Account{pin: "public", contacts: [contact]}]}
    opts = [field_policies: %{code: :drop, pin: :keep}]

    assert {:ok, result} = Obscura.redact(input, opts)
    assert %{users: [%Account{pin: "public", contacts: [child]}]} = result.data
    assert child == %Contact{pin: nil, email: "[EMAIL]", extra: %{}}

    prefix = [:users, 0, :contacts, 0]

    assert Enum.sort(Enum.map(result.items, & &1.path)) ==
             [prefix ++ [:email], prefix ++ [:extra, :code], prefix ++ [:pin]]

    assert {:ok, items} = Structured.analyze(input, opts)
    assert items == result.items

    assert {:ok, flat} = Obscura.redact(input, [preserve_structs: false] ++ opts)
    assert flat.data == %{users: [%{pin: "public", contacts: [%{email: "[EMAIL]", extra: %{}}]}]}
  end

  test "a parent keep policy cannot override sensitive keys deeper in the tree" do
    input = %Account{contacts: [%{pin: "private"}]}
    assert {:ok, result} = Obscura.redact(input, field_policies: %{pin: :drop})
    assert result.data.contacts == [%{}]
  end

  test "redaction rules still protect repeated keys in ordinary nested containers" do
    input = %Credentials{
      pin: "private",
      code: 123,
      note: "private",
      details: [%{pin: "private", code: 123, note: "private"}, [pin: "private"]]
    }

    assert {:ok, result} = Obscura.redact(input)
    assert result.data.details == [%{code: "hidden", note: ""}, []]
    assert Enum.any?(result.items, &(&1.path == [:details, 1, :pin]))

    assert {:ok, stricter} = Obscura.redact(input, field_policies: %{code: :drop})
    assert stricter.data.details == [%{note: ""}, []]
  end

  test "derived traversal respects the original depth budget and item paths" do
    input = %{contact: %Contact{pin: "private", email: "a@example.org", extra: "ok"}}
    assert {:error, :max_depth_exceeded} = Obscura.redact(input, max_depth: 1)
    assert {:ok, result} = Obscura.redact(input, max_depth: 2)
    assert Enum.any?(result.items, &(&1.path == [:contact, :pin]))
  end

  test "invalid field policies fail even for absent fields and do not echo keys or values" do
    for policy <- [
          :drpo,
          nil,
          {:operator},
          {:replace, 123},
          {:entity, "email"},
          {:entity, nil},
          {:entity, false},
          {:drop, "private"}
        ] do
      assert {:error, %Error{field: :field_policies} = error} =
               Obscura.redact(%{}, field_policies: %{"private" => policy})

      refute inspect(error) =~ "private"
    end

    assert {:error, %Error{field: :field_policies}} =
             Obscura.redact(%{password: "private"}, field_policies: [password: :drpo])

    assert {:error, %Error{field: :field_policies}} =
             Obscura.redact(%Account{contacts: [%Invalid{password: "private"}]})
  end

  test "invalid or ambiguous policy collections cannot silently override policies" do
    for fields <- [%URI{}, [pin: :drop, pin: :keep], [pin: :drpo, pin: :keep]] do
      assert {:error, %Error{field: :field_policies}} =
               Obscura.redact(%{}, field_policies: fields)
    end
  end

  test "whole-value replacement and drop accept non-string values" do
    data = %{"pin" => 1234, "details" => %{payload: "private"}, "token" => false}
    policies = %{"pin" => {:replace, "hidden"}, "details" => :drop}
    assert {:ok, result} = Obscura.redact(data, field_policies: policies)
    assert result.data == %{"pin" => "hidden", "token" => "[REDACTED]"}
  end

  test "malformed policy shapes, invalid text and unsupported entities return errors" do
    assert {:error, %Error{field: :field_policies}} =
             Obscura.redact(%{}, field_policies: %{pin: {:replace, <<255>>}})

    assert {:error, :invalid_utf8} =
             Obscura.redact(%{pin: <<255>>},
               field_policies: %{pin: {:operator, %{type: :redact}}}
             )

    assert {:error, {:unsupported_entities, [:emial]}} =
             Obscura.redact(%{pin: "private"}, field_policies: %{pin: {:entity, :emial}})
  end

  test "string-only policies on other field types return value-safe errors" do
    for policy <- [{:operator, %{type: :redact}}, {:entity, :email}],
        value <- [12_345, nil, ["private"], %{nested: "private"}] do
      assert {:error, %Error{field: :field_policies, reason: :expected_binary} = error} =
               Obscura.redact(%{password: value}, field_policies: %{password: policy})

      refute inspect(error) =~ "private"
    end
  end

  test "whole-field pseudonyms use the supplied vault and token options" do
    vault = start_supervised!(Memory)

    opts = [
      vault: vault,
      token_width: 5,
      token_case: :lower,
      field_policies: %{pin: {:operator, %{type: :pseudonymize}}}
    ]

    input = [%{pin: "private"}, %{pin: "private"}]
    assert {:ok, result} = Obscura.redact(input, opts)
    assert result.data == [%{pin: "<<field_00001>>"}, %{pin: "<<field_00001>>"}]
    assert {:ok, ^input} = Obscura.rehydrate(result.data, vault: vault)
    assert {:error, %Error{field: :vault}} = Obscura.redact(input, Keyword.delete(opts, :vault))
  end

  test "literal drop atoms survive in maps, keywords and explicitly kept fields" do
    input = %{status: :drop, entries: [a: :drop, b: :drop, c: :drop]}
    assert {:ok, result} = Obscura.redact(input, field_policies: %{b: :keep, c: :drop})
    assert result.data == %{status: :drop, entries: [a: :drop, b: :drop]}
    assert [%{path: [:entries, :c], operator: :drop}] = result.items
  end
end
