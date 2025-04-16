# Used by "mix format"
[
  inputs: ["{mix,.formatter}.exs", "{config,lib,test}/**/*.{ex,exs}"],
  import_deps: [
    :phoenix,
    :ecto,
    :typed_struct,
    :open_api_spex
  ]
]
