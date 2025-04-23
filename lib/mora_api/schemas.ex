defmodule MoraApi.Schemas do
  require OpenApiSpex
  alias OpenApiSpex.Schema
  alias OpenApiSpex.Reference

  # check here: https://github.com/open-api-spex/open_api_spex/blob/master/examples/phoenix_app/lib/phoenix_app_web/schemas.ex for examples

  # this file is only for components

  defmodule AndOrExpression do
    OpenApiSpex.schema(%{
      title: "AndOrExpression",
      description: "A logical expression with :and / :or combining strings or nested expressions",
      anyOf: [
        %Schema{type: :string},
        %Schema{
          type: :object,
          properties: %{
            and: %Schema{
              type: :array,
              items: %Reference{"$ref": "#/components/schemas/AndOrExpression"}
            }
          },
          required: [:and]
        },
        %Schema{
          type: :object,
          properties: %{
            or: %Schema{
              type: :array,
              items: %Reference{"$ref": "#/components/schemas/AndOrExpression"}
            }
          },
          required: [:or]
        }
      ]
    })
  end

  def all_components do
    %{
      AndOrExpression: AndOrExpression
    }
  end
end
