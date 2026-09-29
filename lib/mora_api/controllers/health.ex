defmodule MoraApi.Controllers.Health do
  @moduledoc """
  Liveness and readiness for load balancers and orchestrators.

  Kept out of the authenticated API pipeline on purpose: a probe has no bearer token,
  and these endpoints expose nothing about the system beyond whether dependencies are
  reachable.
  """

  use MoraApi, :controller

  alias Mora.Health

  def live(conn, _params) do
    conn
    |> put_status(:ok)
    |> json(Health.live())
  end

  def ready(conn, _params) do
    result = Health.ready()

    conn
    |> put_status(Health.status_code(result))
    |> json(result)
  end
end
