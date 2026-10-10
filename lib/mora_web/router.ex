defmodule MoraWeb.Router do
  use MoraWeb, :router

  @swagger_ui_config [
    path: "/api/spec/openapi",
    default_model_expand_depth: 3,
    display_operation_id: true,
    csp_nonce_assign_key: %{script: :script_src_nonce, style: :style_src_nonce}
  ]

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {MoraWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]

    plug OpenApiSpex.Plug.PutApiSpec, module: MoraWeb.ApiSpec
  end

  # Serve OpenAPI spec from MoraApi
  scope "/api" do
    forward "/", MoraApi.Router
  end

  scope "/" do
    pipe_through :browser

    get "/", MoraWeb.PageController, :home
    get "/swaggerui", OpenApiSpex.Plug.SwaggerUI, @swagger_ui_config
  end

  # The ads-manager UI. Session auth rather than the API's bearer tokens: a browser
  # holds a cookie, and a LiveView cannot write the session after mount, so login is
  # a controller. The tenant is chosen at login and lives in the session — the
  # LiveViews read it from there and never from a URL or form parameter.
  scope "/manager", MoraWeb.Manager do
    pipe_through :browser

    get "/login", SessionController, :new
    post "/login", SessionController, :create
    delete "/logout", SessionController, :delete
  end

  scope "/manager", MoraWeb.Manager do
    pipe_through :browser

    live_session :manager,
      root_layout: {MoraWeb.Layouts, :root},
      layout: {MoraWeb.Layouts, :manager},
      on_mount: [{MoraWeb.Manager.AuthHook, :ensure_authenticated}] do
      live "/", DashboardLive, :index
      live "/campaigns", CampaignsLive, :index
      live "/campaigns/new", CampaignLive, :new
      live "/campaigns/:id", CampaignLive, :show
      live "/campaigns/:id/edit", CampaignLive, :edit
      live "/campaigns/:campaign_id/ads/new", AdFormLive, :new
      live "/ads/:id/edit", AdFormLive, :edit
      live "/creatives", CreativesLive, :index
      live "/creatives/new", CreativeFormLive, :new
      live "/creatives/:id/edit", CreativeFormLive, :edit
      live "/accounts", AccountsLive, :index
      live "/accounts/:id/edit", AccountFormLive, :edit
      live "/test-drive", TestDriveLive, :index
    end
  end

  # Other scopes may use custom stacks.
  # scope "/api" do
  #   pipe_through(:api)

  #   get("/openapi", OpenApiSpex.Plug.RenderSpec, :show)
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:mora, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: MoraWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
