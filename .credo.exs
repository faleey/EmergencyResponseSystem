# Credo's defaults in strict mode (`mix credo`), with these differences.
%{
  configs: [
    %{
      name: "default",
      strict: true,
      checks: %{
        extra: [
          # The defaults (2 and 9) would have a third of the context functions rewritten.
          # A rule in a transaction is a `case` in an `if` in a function; and a function
          # that decides between a dozen named cases is easier to read in one piece.
          {Credo.Check.Refactor.Nesting, max_nesting: 3},
          {Credo.Check.Refactor.CyclomaticComplexity, max_complexity: 13}
        ],
        disabled: [
          # A module named once is clearer with its full name than with an alias far above.
          {Credo.Check.Design.AliasUsage, []}
        ]
      }
    }
  ]
}
