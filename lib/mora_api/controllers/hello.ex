defmodule MoraApi.Controllers.Hello do
  use MoraApi, :controller
  use OpenApiSpex.ControllerSpecs

  tags(["hello"])

  # defmodule HelloResponse do
  #   require OpenApiSpex

  #   @behaviour OpenApiSpex.Schema

  #   def schema do
  #     %OpenApiSpex.Schema{
  #       type: :object,
  #       properties: %{
  #         message: %OpenApiSpex.Schema{
  #           type: :string,
  #           example: "Hello from API"
  #         }
  #       },
  #       required: [:message]
  #     }
  #   end
  # end

  operation :index,
    summary: "hello",
    responses: [
      ok:
        {"hello world response", "application/json",
         %OpenApiSpex.Schema{
           type: :object,
           properties: %{
             message: %OpenApiSpex.Schema{
               type: :string,
               example: "Hello from API"
             }
           },
           required: [:message]
         }}
    ]

  def index(conn, _params) do
    json(conn, %{message: "Hello from API"})
  end
end
