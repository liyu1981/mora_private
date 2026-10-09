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

  # Everything the authenticated :api pipeline does, plus the manage scope. The
  # ads manager's write routes sit behind this, so a serving token — the kind that
  # sits in a publisher's config — cannot raise a budget cap.
  pipeline :manage_api do
    plug :accepts, ["json"]
    plug MoraApi.Plugs.ReleaseScope
    plug OpenApiSpex.Plug.PutApiSpec, module: MoraApi.ApiSpec
    plug MoraApi.Plugs.Auth
    plug MoraApi.Plugs.RequireScope, "manage"
    plug MoraApi.Plugs.RateLimit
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

  # The ads manager: campaign management and metrics, authenticated by the same
  # publisher token as the serving API and scoped to its adp_id. These routes need
  # Postgres (the ledger) and OpenSearch (write-through re-index), so they belong
  # to the serving role; ReleaseScope refuses them elsewhere. The `manage` scope
  # gates them on top of authentication: a serving token cannot manage.
  scope "/v1", MoraApi.Controllers.Manager, as: :manager do
    pipe_through :manage_api

    resources "/accounts", Accounts, only: [:index, :create, :show, :update]

    # only: rather than except: — the HTML form routes (new/edit) that Phoenix
    # generates by default have no meaning for a JSON API
    resources "/campaigns", Campaigns, only: [:index, :create, :show, :update]
    # verbs, not a status field: an archived campaign cannot be PATCHed back to
    # life, and editing a name cannot restart delivery
    post "/campaigns/:id/pause", Campaigns, :pause
    post "/campaigns/:id/resume", Campaigns, :resume
    post "/campaigns/:id/archive", Campaigns, :archive

    resources "/creatives", Creatives, only: [:index, :create, :show, :update]

    resources "/ads", Ads, only: [:index, :create, :show, :update]
    post "/ads/:id/pause", Ads, :pause
    post "/ads/:id/resume", Ads, :resume
    post "/ads/:id/archive", Ads, :archive
    get "/ads/:id/budget", Ads, :budget
    put "/ads/:id/budget", Ads, :set_budget
  end

  scope "/v1", MoraApi.Controllers.Manager, as: :manager do
    pipe_through :manage_api

    get "/metrics/summary", Metrics, :summary
    get "/metrics/campaigns", Metrics, :campaigns
    get "/metrics/ads", Metrics, :ads
    get "/metrics/series", Metrics, :series
    # the ClickHouse-backed delivery metrics, as opposed to the ledger-backed ones
    # above; a node without the analytics store answers 503 rather than zeroes
    get "/metrics/delivery/summary", DeliveryMetrics, :summary
    get "/metrics/delivery/campaigns", DeliveryMetrics, :campaigns
    get "/metrics/delivery/ads", DeliveryMetrics, :ads
    get "/metrics/delivery/series", DeliveryMetrics, :series
    get "/audit", Audit, :index
  end

  scope "/", MoraApi do
    match :*, "/*path", Controllers.Fallback, :not_found
  end
end
