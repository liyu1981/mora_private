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
