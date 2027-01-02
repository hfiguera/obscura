Code.require_file("profile_runner.exs", __DIR__)

[codec, count, output | options] = System.argv()

mode =
  case options do
    [] -> "original"
    [m] when m in ["copy", "default"] -> m
  end

CodecProfile.run(codec, String.to_integer(count), output, mode)
