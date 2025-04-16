defmodule MoraApi.Controllers.Hello do
  use MoraApi, :controller

  def index(conn, _params) do
    json(conn, %{message: "Hello from API"})
  end
end
