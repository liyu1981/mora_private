defmodule Mora.Repo do
  use Ecto.Repo,
    otp_app: :mora,
    adapter: Ecto.Adapters.Postgres,
    priv: "priv/repo"
end
