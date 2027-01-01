alias Obscura.Tiktoken
alias Obscura.Tiktoken.Encoding

for name <- Tiktoken.list_encoding_names() do
  enc = Tiktoken.get_encoding!(name)

  cases =
    for segment <- [
          "ab",
          "ffaa",
          "prefix",
          "alphabet",
          "员工编号",
          "👩🏽‍💻",
          "é",
          "e\u0301",
          "0000",
          " ",
          "\r\n"
        ],
        n <- [1, 2, 7, 15, 16, 17, 31, 32, 33, 63, 64, 65, 127, 128, 129, 256] do
      text = "Employee ID: HR-483921 " <> String.duplicate(segment, n) <> " order: 672184"
      ids = Encoding.encode_ordinary!(enc, text)
      {:ok, {^text, starts}} = Encoding.decode_with_offsets(enc, ids)
      ^text = Encoding.decode_bytes!(enc, ids)
      {ids, starts}
    end

  IO.puts([
    name,
    " ",
    to_string(length(cases)),
    " ",
    Base.encode16(:crypto.hash(:sha256, :erlang.term_to_binary(cases)))
  ])
end
