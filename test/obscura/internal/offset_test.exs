defmodule Obscura.Internal.OffsetTest do
  use ExUnit.Case, async: true

  alias Obscura.Internal.Offset

  test "exclusive ranges count Unicode code points, including combining marks" do
    text = "e\u0301🌍!"
    span = %{byte_start: 3, byte_end: 7, char_start: 2, char_end: 3, value: "🌍"}

    assert Offset.byte_to_char(text, 3) == {:ok, 2}
    assert Offset.char_to_byte(text, 3) == {:ok, 7}
    assert Offset.slice_bytes(text, 3, 7) == {:ok, "🌍"}
    assert :ok = Offset.validate_span(text, span)
    assert Offset.byte_to_char(text, 4) == {:error, {:byte_offset_not_on_boundary, 4}}

    assert {:error, {:char_byte_offset_mismatch, _}} =
             Offset.validate_span(text, %{span | char_start: 1})
  end
end
