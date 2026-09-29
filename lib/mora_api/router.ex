defmodule MoraApi.Router do
  use Phoenix.Router

  # Role scoping runs first: whether this node serves the route at all is independent
  # of whether the caller is authenticated, and it should not spend a token decrypt to
  # find out. Then auth, then the rate limit, which is scoped to the authenticated
  # publisher.
  pipeline :api do
    plug :accepts, ["json"]
    plug MoraApi.Plugs.ReleaseScope
    plug OpenApiSpex.Plug.PutApiSpec, module: MoraApi.ApiSpec
    plug MoraApi.Plugs.Auth
    plug MoraApi.Plugs.RateLimit
  end

  # a tracking pixel is a signed URL fired by an <img src>: no header, so the
  # signature is the credential, and the rate limit is per publisher
  pipeline :public_api do
    plug :accepts, ["json"]
    plug MoraApi.Plugs.ReleaseScope
    plug OpenApiSpex.Plug.PutApiSpec, module: MoraApi.ApiSpec
    plug MoraApi.Plugs.Auth
    plug MoraApi.Plugs.RateLimit
  end

  # probes answer in either role, and must not require a credential
  pipeline :public_unauthenticated do
    plug :accepts, ["json"]
    plug MoraApi.Plugs.ReleaseScope
  end

  scope "/spec", MoraApi do
    pipe_through :public_unauthenticated

    get "/openapi", Controllers.OpenApi, :openapi
  end

  scope "/", MoraApi do
    pipe_through :public_unauthenticated

    # probes: no credential, and deliberately outside the authenticated pipeline
    get "/health/live", Controllers.Health, :live
    get "/health/ready", Controllers.Health, :ready
  end

  # the tracking pixel: authenticated by the HMAC signature in its own URL
  scope "/", MoraApi do
    pipe_through :public_api

    match :*, "/event", Controllers.Event, :index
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
