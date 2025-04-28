defmodule Mora.ChRepo do
  use Ecto.Repo,
    otp_app: :mora,
    adapter: Ecto.Adapters.ClickHouse,
    priv: "priv/ch_repo"
end
