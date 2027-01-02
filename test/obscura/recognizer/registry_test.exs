defmodule Obscura.Recognizer.RegistryTest do
  use ExUnit.Case, async: true

  alias Obscura.Recognizer.Email
  alias Obscura.Recognizer.Phone
  alias Obscura.Recognizer.Registry

  test "default expansion preserves custom order and the first options for a module" do
    email = {Email, explain: true}
    recognizers = [Phone, :default, email, {Email, explain: false}]

    assert {:ok, [Phone, ^email]} =
             Registry.fetch([:email, :phone], built_ins: false, recognizers: recognizers)
  end

  test "validation stops at the first unknown recognizer" do
    assert {:error, {:unknown_recognizer, nil}} =
             Registry.fetch([:email], recognizers: [Email, nil, :unknown])
  end
end
