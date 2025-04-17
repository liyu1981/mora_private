defmodule MoraApi.Schemas do
  require OpenApiSpex
  alias OpenApiSpex.Schema

  # check here: https://github.com/open-api-spex/open_api_spex/blob/master/examples/phoenix_app/lib/phoenix_app_web/schemas.ex for examples

  defmodule EventParams do
    require OpenApiSpex
    @behaviour OpenApiSpex.Schema

    OpenApiSpex.schema(%{
      title: "Event body params",
      description: "params passed to event API by POST",
      type: :object,
      properties: %{
        id: %Schema{type: :string},
        target_id: %Schema{type: :string},
        type: %Schema{type: :integer},
        timestamp: %Schema{type: :string, format: :"date-time"},
        user_id: %Schema{type: :string},
        session_id: %Schema{type: :string},
        context: %Schema{type: :object}
      },
      example: %{
        "id" => "CdO_hvDqURrghhE2-1MXv",
        "target_id" => "CgImZdncxoVV_oyt8HjDq",
        "type" => 0,
        "timestamp" => "2023-10-01T12:00:00Z",
        "user_id" => "user123",
        "session_id" => "session456",
        "context" => %{
          "key1" => "value1",
          "key2" => "value2"
        }
      },
      required: [],
      additionalProperties: false
    })
  end
end
