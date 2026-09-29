defmodule MoraApi.Controllers.AdServeSchemas do
  require OpenApiSpex
  alias Mora.Auction.SlotWeightGenerator
  alias OpenApiSpex.Reference
  alias OpenApiSpex.Schema

  defmodule AdServeBody do
    OpenApiSpex.schema(%{
      title: "AdServeBody",
      description: "The params for which/how/what to return",
      type: :object,
      properties: %{
        auction_type: %Schema{type: :string, enum: ["gsp", "vcg"], default: "gsp"},
        slot_weighting: %Schema{
          type: :string,
          enum: SlotWeightGenerator.strategies(),
          description:
            "Position weighting applied to the requested slots. Omit for plain second price, where every position is worth the same."
        },
        objective: %Schema{type: :string, enum: ["reach", "conversion"]},
        recall: %Schema{
          oneOf: [
            %Schema{
              title: "KeywordRecall",
              type: :object,
              properties: %{
                type: %Schema{type: :string, enum: ["keyword"]},
                expr: %Reference{"$ref": "#/components/schemas/GeneralExpression"}
              },
              required: [:type, :expr]
            },
            %Schema{
              title: "CategoryRecall",
              type: :object,
              properties: %{
                type: %Schema{type: :string, enum: ["category"]},
                expr: %Reference{"$ref": "#/components/schemas/GeneralExpression"}
              },
              required: [:type, :expr]
            },
            %Schema{
              title: "CustomQueryRecall",
              type: :object,
              properties: %{
                type: %Schema{type: :string, enum: ["custom_query"]},
                query: %Schema{type: :object}
              },
              required: [:type, :query]
            }
          ]
        },
        slots: %Schema{
          type: :array,
          items: %Schema{type: :string}
        },
        user_id: %Schema{type: :string},
        session_id: %Schema{type: :string}
      },
      example: %{
        auction_type: "gsp",
        objective: "reach",
        recall: %{
          type: "keyword",
          expr: "iphone"
        },
        slots: ["slot1", "slot2"],
        user_id: "user123",
        session_id: "session456"
      },
      # Once https://github.com/open-api-spex/open_api_spex/pull/654 ships, this can
      # become a real `examples:` map instead of a single `example:`.
      # examples: %{
      #   "recall with single keyword" => %{
      #     type: "gsp",
      #     objective: "reach",
      #     recall: %{
      #       type: "keyword",
      #       expr: "iphone"
      #     },
      #     slots: ["slot1", "slot2"],
      #     user_id: "user123",
      #     session_id: "session456"
      #   },
      #   "recall with custom query" => %{
      #     type: "vcg",
      #     objective: "conversion",
      #     recall: %{
      #       type: "custom_query",
      #       query: %{
      #         "bool" => %{
      #           "must" => [
      #             %{"match" => %{"keyword" => "washer"}},
      #             %{"range" => %{"year" => %{"gte" => 1900, "lte" => 1950}}}
      #           ]
      #         }
      #       }
      #     },
      #     slots: ["slot1", "slot2"],
      #     user_id: "user123",
      #     session_id: "session456"
      #   },
      #   "recall with category expression" => %{
      #     type: "gsp",
      #     objective: "reach",
      #     recall: %{
      #       type: "category",
      #       expr: %{or: ["iphone", "android"]}
      #     },
      #     slots: ["slot1", "slot2"],
      #     user_id: "user123",
      #     session_id: "session456"
      #   }
      # },
      required: [:objective, :recall, :slots],
      additionalProperties: false
    })
  end

  def all_components do
    %{
      AdServeBody: AdServeBody
    }
  end
end
