defmodule MoraApi.Controllers.OpenApi do
  use MoraApi, :controller

  def openapi(conn, _params) do
    spec = MoraApi.ApiSpec.spec()
    json(conn, spec)
  end
end
