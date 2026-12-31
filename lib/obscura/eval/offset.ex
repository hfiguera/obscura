defmodule Obscura.Eval.Offset do
  @moduledoc """
  Compatibility entry points for existing evaluation scripts and fixtures.
  """

  alias Obscura.Internal.Offset

  @type span :: Offset.span()

  defdelegate byte_to_char(text, byte_offset), to: Offset
  defdelegate char_to_byte(text, char_offset), to: Offset
  defdelegate slice_bytes(text, byte_start, byte_end), to: Offset
  defdelegate validate_span(text, span), to: Offset
end
