defmodule MoraApi.ApiSpec do
  alias MoraApi.Controllers.AdServeSchemas
  alias MoraApi.Controllers.EventSchemas
  alias MoraApi.Controllers.ManagerSchemas
  alias OpenApiSpex.{Components, Info, OpenApi, Paths, SecurityScheme, Server}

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
          |> Map.merge(EventSchemas.all_components())
          |> Map.merge(AdServeSchemas.all_components())
          |> Map.merge(ManagerSchemas.all_components())
      },
      security: [%{"authorization" => []}]
    }
    |> OpenApiSpex.resolve_schema_modules()
  end
end
