%{
  configs: [
    %{
      name: "default",
      files: %{
        included: ["lib/", "tooling/", "test/", "fixtures/"],
        excluded: ["_build/", "deps/"]
      },
      plugins: [{ExSlop, []}]
    }
  ]
}
