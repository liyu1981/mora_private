defmodule MoraApi.ApiSpec do
  alias OpenApiSpex.{OpenApi, Info, Server, Paths, Components, SecurityScheme}

  def spec do
    %OpenApi{
      info: %Info{
        title: "Project Mora API",
        version: "1.0.0"
      },
      servers: [
        %Server{url: "/api"}
      ],
      paths: Paths.from_router(MoraApi.Router),
      components: %Components{
        securitySchemes: %{"authorization" => %SecurityScheme{type: "http", scheme: "bearer"}},
        schemas:
          %{}
          |> Map.merge(MoraApi.Schemas.all_components())
          |> Map.merge(MoraApi.Controllers.EventSchemas.all_components())
          |> Map.merge(MoraApi.Controllers.AuctionSchemas.all_components())
      },
      security: [%{"authorization" => []}]
    }
    |> OpenApiSpex.resolve_schema_modules()
  end
end
