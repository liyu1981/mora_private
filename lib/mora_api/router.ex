defmodule MoraApi.Router do
  use Phoenix.Router

  pipeline :api do
    plug :accepts, ["json"]
    plug OpenApiSpex.Plug.PutApiSpec, module: MoraApi.ApiSpec
    plug MoraApi.Plugs.Auth
  end

  pipeline :public_api do
    plug :accepts, ["json"]
    plug OpenApiSpex.Plug.PutApiSpec, module: MoraApi.ApiSpec
  end

  scope "/spec", MoraApi do
    pipe_through :public_api

    get "/openapi", Controllers.OpenApi, :openapi
  end

  scope "/", MoraApi do
    pipe_through :api

    get "/hello", Controllers.Hello, :index
    get "/event", Controllers.Event, :index
    post "/event", Controllers.Event, :index
    post "/ad_serve", Controllers.AdServe, :index
  end

  scope "/", MoraApi do
    match :*, "/*path", Controllers.Fallback, :not_found
  end
end
