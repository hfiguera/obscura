defmodule CodecCopy do
  @moduledoc false

  def decode(Jason, data), do: Jason.decode(data, strings: :copy)

  def decode(JSON, data) do
    case JSON.decode(data, nil, string: &:binary.copy/1) do
      {value, nil, ""} -> {:ok, value}
      {_, nil, _rest} -> {:error, :trailing_data}
      {:error, _} = error -> error
    end
  end
end
