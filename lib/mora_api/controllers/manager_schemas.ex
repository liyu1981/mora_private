defmodule MoraApi.Controllers.ManagerSchemas do
  @moduledoc """
  OpenApiSpex schemas for the ads-manager API.

  Kept loose on purpose: the resources are maps whose keys the API may grow (a new
  budget field, a new rate), and a generation-time client lock on the exact key set
  would break on additive change. What is pinned is the contract that matters —
  ids are strings, money is integer micros with a float convenience value alongside,
  enums are strings, and timestamps are ISO8601.
  """

  require OpenApiSpex
  alias OpenApiSpex.Reference
  alias OpenApiSpex.Schema

  # Shared building blocks. These are modules rather than functions or attributes
  # because the schema modules below are compiled inside this one's body and can
  # only reference things that already exist by name.
  defmodule EventCounts do
    OpenApiSpex.schema(%{
      title: "ManagerEventCounts",
      type: :object,
      description: "counts by ledger kind",
      properties: %{
        impressions: %OpenApiSpex.Schema{type: :integer},
        clicks: %OpenApiSpex.Schema{type: :integer},
        actions: %OpenApiSpex.Schema{type: :integer},
        adjustments: %OpenApiSpex.Schema{type: :integer}
      }
    })
  end

  defmodule Rates do
    OpenApiSpex.schema(%{
      title: "ManagerRates",
      type: :object,
      description:
        "derived rates; each is null when its denominator is zero — an undefined rate, not a zero one",
      properties: %{
        ctr: %OpenApiSpex.Schema{type: :number, nullable: true},
        cvr: %OpenApiSpex.Schema{type: :number, nullable: true},
        cpc: %OpenApiSpex.Schema{type: :number, nullable: true},
        cpa: %OpenApiSpex.Schema{type: :number, nullable: true},
        cpm: %OpenApiSpex.Schema{type: :number, nullable: true}
      }
    })
  end

  defmodule Error do
    OpenApiSpex.schema(%{
      title: "ManagerError",
      description:
        "An error body: a stable machine-readable `error` string, plus `details` for validation failures",
      type: :object,
      properties: %{
        error: %Schema{type: :string},
        details: %Schema{type: :object, description: "field => messages, present on 422"}
      },
      required: [:error],
      example: %{
        error: "validation failed",
        details: %{placement: ["must name at least one slot"]}
      }
    })
  end

  defmodule Account do
    OpenApiSpex.schema(%{
      title: "ManagerAccount",
      type: :object,
      properties: %{
        id: %Schema{type: :string, description: "nanoid"},
        name: %Schema{type: :string},
        status: %Schema{type: :string, enum: ~w(active inactive archived)},
        currency: %Schema{type: :string},
        timezone: %Schema{type: :string},
        inserted_at: %Schema{type: :string, format: :date_time},
        updated_at: %Schema{type: :string, format: :date_time}
      },
      example: %{id: "acct_1", name: "Acme", status: "active", currency: "USD", timezone: "UTC"}
    })
  end

  defmodule AccountCreate do
    OpenApiSpex.schema(%{
      title: "ManagerAccountCreate",
      type: :object,
      properties: %{
        name: %Schema{type: :string},
        currency: %Schema{type: :string, description: "3-letter ISO code", default: "USD"},
        timezone: %Schema{type: :string}
      },
      required: [:name],
      additionalProperties: false
    })
  end

  defmodule AccountUpdate do
    OpenApiSpex.schema(%{
      title: "ManagerAccountUpdate",
      type: :object,
      properties: %{
        name: %Schema{type: :string},
        currency: %Schema{type: :string},
        timezone: %Schema{type: :string},
        expected_updated_at: %Schema{
          type: :string,
          format: :date_time,
          description:
            "optimistic concurrency: the update is refused with 409 if the entity has changed since"
        }
      },
      additionalProperties: false
    })
  end

  defmodule Campaign do
    OpenApiSpex.schema(%{
      title: "ManagerCampaign",
      type: :object,
      properties: %{
        id: %Schema{type: :string, description: "nanoid"},
        account_id: %Schema{type: :string},
        name: %Schema{type: :string},
        objective: %Schema{type: :string, enum: ["reach", "conversion"]},
        status: %Schema{type: :string, enum: ~w(active inactive archived)},
        placement: %Schema{
          type: :object,
          description: "must name at least one slot: {\"slot_id\": ...} or {\"slot_ids\": [...]}",
          example: %{"slot_ids" => ["slot1", "slot2"]}
        },
        audience_target: %Schema{
          type: :object,
          description: "targeting expression; empty means everyone",
          example: %{"and" => [["male", []], ["age_between", [18, 35]]]}
        },
        inserted_at: %Schema{type: :string, format: :date_time},
        updated_at: %Schema{type: :string, format: :date_time}
      },
      example: %{
        id: "camp_1",
        account_id: "acct_1",
        name: "iPhone reach",
        objective: "reach",
        status: "active",
        placement: %{"slot_ids" => ["slot1"]},
        audience_target: %{}
      }
    })
  end

  defmodule CampaignCreate do
    OpenApiSpex.schema(%{
      title: "ManagerCampaignCreate",
      type: :object,
      properties: %{
        name: %Schema{type: :string},
        account_id: %Schema{type: :string, description: "must be an account of this publisher"},
        objective: %Schema{type: :string, enum: ["reach", "conversion"]},
        placement: %Schema{type: :object},
        audience_target: %Schema{type: :object}
      },
      required: [:name, :account_id],
      additionalProperties: false
    })
  end

  defmodule CampaignUpdate do
    OpenApiSpex.schema(%{
      title: "ManagerCampaignUpdate",
      type: :object,
      properties: %{
        name: %Schema{type: :string},
        account_id: %Schema{type: :string},
        objective: %Schema{type: :string, enum: ["reach", "conversion"]},
        placement: %Schema{type: :object},
        audience_target: %Schema{type: :object},
        expected_updated_at: %Schema{type: :string, format: :date_time}
      },
      additionalProperties: false
    })
  end

  defmodule Creative do
    OpenApiSpex.schema(%{
      title: "ManagerCreative",
      type: :object,
      properties: %{
        id: %Schema{type: :string, description: "nanoid"},
        account_id: %Schema{type: :string},
        name: %Schema{type: :string},
        status: %Schema{type: :string, enum: ~w(active inactive archived)},
        format: %Schema{type: :string, enum: ~w(image native video html)},
        creative_spec: %Schema{
          type: :object,
          description: "renderable spec; keywords/categories feed keyword and category recall",
          example: %{
            "image" => "https://example.com/i.png",
            "headline" => "The latest iPhone",
            "keywords" => ["iphone"],
            "categories" => ["electronics"]
          }
        },
        inserted_at: %Schema{type: :string, format: :date_time},
        updated_at: %Schema{type: :string, format: :date_time}
      },
      example: %{id: "cre_1", account_id: "acct_1", name: "iPhone banner", status: "active"}
    })
  end

  defmodule CreativeCreate do
    OpenApiSpex.schema(%{
      title: "ManagerCreativeCreate",
      type: :object,
      properties: %{
        name: %Schema{type: :string},
        account_id: %Schema{type: :string},
        format: %Schema{type: :string, enum: ~w(image native video html)},
        creative_spec: %Schema{type: :object}
      },
      required: [:name],
      additionalProperties: false
    })
  end

  defmodule CreativeUpdate do
    OpenApiSpex.schema(%{
      title: "ManagerCreativeUpdate",
      type: :object,
      properties: %{
        name: %Schema{type: :string},
        status: %Schema{type: :string, enum: ~w(active inactive archived)},
        format: %Schema{type: :string, enum: ~w(image native video html)},
        creative_spec: %Schema{type: :object},
        expected_updated_at: %Schema{type: :string, format: :date_time}
      },
      additionalProperties: false
    })
  end

  defmodule Ad do
    OpenApiSpex.schema(%{
      title: "ManagerAd",
      type: :object,
      properties: %{
        id: %Schema{type: :string, description: "nanoid"},
        campaign_id: %Schema{type: :string},
        creative_id: %Schema{type: :string},
        status: %Schema{type: :string, enum: ~w(active inactive archived)},
        cost_model: %Schema{type: :string, enum: ~w(cpm cpc cpa ocpm)},
        landing_spec: %Schema{type: :object, description: "must include a url"},
        budget: %Schema{
          type: :object,
          description:
            "a fixed bid {\"bid\": 2.5} or a paced {\"amount\": 500, \"start_at\": ..., \"end_at\": ...}",
          example: %{"bid" => 2.5}
        },
        schedule: %Schema{
          type: :object,
          description: "flight window: ISO8601 from < to",
          example: %{"from" => "2026-01-01T00:00:00Z", "to" => "2026-12-31T23:59:59Z"}
        },
        inserted_at: %Schema{type: :string, format: :date_time},
        updated_at: %Schema{type: :string, format: :date_time}
      },
      example: %{
        id: "ad_1",
        campaign_id: "camp_1",
        creative_id: "cre_1",
        status: "active",
        cost_model: "cpm",
        budget: %{"bid" => 2.5}
      }
    })
  end

  defmodule AdCreate do
    OpenApiSpex.schema(%{
      title: "ManagerAdCreate",
      type: :object,
      properties: %{
        campaign_id: %Schema{type: :string},
        creative_id: %Schema{type: :string},
        cost_model: %Schema{type: :string, enum: ~w(cpm cpc cpa ocpm)},
        landing_spec: %Schema{type: :object},
        budget: %Schema{type: :object},
        schedule: %Schema{type: :object}
      },
      required: [:campaign_id],
      additionalProperties: false
    })
  end

  defmodule AdUpdate do
    OpenApiSpex.schema(%{
      title: "ManagerAdUpdate",
      type: :object,
      properties: %{
        campaign_id: %Schema{type: :string},
        creative_id: %Schema{type: :string},
        cost_model: %Schema{type: :string, enum: ~w(cpm cpc cpa ocpm)},
        landing_spec: %Schema{type: :object},
        budget: %Schema{type: :object},
        schedule: %Schema{type: :object},
        expected_updated_at: %Schema{type: :string, format: :date_time}
      },
      additionalProperties: false
    })
  end

  defmodule AdBudget do
    OpenApiSpex.schema(%{
      title: "ManagerAdBudget",
      type: :object,
      properties: %{
        ad_id: %Schema{type: :string},
        day: %Schema{type: :string, format: :date},
        currency: %Schema{type: :string},
        controlled: %Schema{
          type: :boolean,
          description:
            "false when no cap row exists: the ad is not budget-controlled and will not bid"
        },
        cap_micros: %Schema{type: :integer},
        spent_micros: %Schema{type: :integer},
        reserved_micros: %Schema{type: :integer},
        available_micros: %Schema{type: :integer},
        cap: %Schema{type: :number, description: "float convenience value; micros are exact"},
        spent: %Schema{type: :number},
        reserved: %Schema{type: :number},
        available: %Schema{type: :number}
      },
      example: %{
        ad_id: "ad_1",
        day: "2026-06-01",
        currency: "USD",
        controlled: true,
        cap_micros: 100_000_000,
        spent_micros: 12_500_000,
        reserved_micros: 2_000_000,
        available_micros: 85_500_000,
        cap: 100.0,
        spent: 12.5,
        reserved: 2.0,
        available: 85.5
      }
    })
  end

  defmodule AdBudgetSet do
    OpenApiSpex.schema(%{
      title: "ManagerAdBudgetSet",
      type: :object,
      properties: %{
        cap_amount: %Schema{type: :number, description: "daily cap in the major currency unit"},
        currency: %Schema{type: :string, default: "USD"},
        day: %Schema{type: :string, format: :date, description: "budget day (default today, UTC)"},
        reset: %Schema{
          type: :boolean,
          default: false,
          description:
            "deliberately start the day over: zeroes the totals AND closes outstanding reservations"
        }
      },
      required: [:cap_amount],
      additionalProperties: false
    })
  end

  defmodule MetricsSummary do
    OpenApiSpex.schema(%{
      title: "ManagerMetricsSummary",
      type: :object,
      properties: %{
        window: %Schema{
          type: :object,
          properties: %{
            from: %Schema{type: :string, format: :date_time},
            to: %Schema{type: :string, format: :date_time}
          }
        },
        currency: %Schema{type: :string},
        spend_micros: %Schema{type: :integer},
        spend: %Schema{type: :number},
        events: %Reference{"$ref": "#/components/schemas/ManagerEventCounts"},
        rates: %Reference{"$ref": "#/components/schemas/ManagerRates"},
        budget_today: %Schema{
          type: :object,
          description: "the tenant's aggregate budget position for today"
        },
        freshness: %Schema{
          type: :object,
          description:
            "the rollup watermark; under_reported=true means the ledger has activity the rollup has not absorbed",
          properties: %{
            rollup_through: %Schema{type: :string, format: :date, nullable: true},
            ledger_through: %Schema{type: :string, format: :date_time, nullable: true},
            under_reported: %Schema{type: :boolean}
          }
        }
      },
      example: %{
        spend_micros: 12_500_000,
        spend: 12.5,
        events: %{impressions: 1000, clicks: 25, actions: 3, adjustments: 0},
        rates: %{ctr: 0.025, cvr: 0.12, cpc: 0.5, cpa: 4.1667, cpm: 12.5}
      }
    })
  end

  defmodule MetricsBreakdown do
    OpenApiSpex.schema(%{
      title: "ManagerMetricsBreakdown",
      type: :array,
      description: "per-campaign or per-ad rows, sorted by spend descending",
      items: %Schema{
        type: :object,
        properties: %{
          id: %Schema{type: :string},
          name: %Schema{type: :string, nullable: true},
          spend_micros: %Schema{type: :integer},
          spend: %Schema{type: :number},
          events: %Reference{"$ref": "#/components/schemas/ManagerEventCounts"},
          rates: %Reference{"$ref": "#/components/schemas/ManagerRates"}
        }
      }
    })
  end

  defmodule MetricsSeries do
    OpenApiSpex.schema(%{
      title: "ManagerMetricsSeries",
      type: :array,
      description: "one row per day in the window, dense (no holes)",
      items: %Schema{
        type: :object,
        properties: %{
          day: %Schema{type: :string, format: :date},
          spend_micros: %Schema{type: :integer},
          spend: %Schema{type: :number},
          events: %Reference{"$ref": "#/components/schemas/ManagerEventCounts"},
          rates: %Reference{"$ref": "#/components/schemas/ManagerRates"}
        }
      }
    })
  end

  defmodule AuditList do
    OpenApiSpex.schema(%{
      title: "ManagerAuditList",
      type: :array,
      description:
        "audit entries, newest first; each names the actor, action, entity and the fields that moved",
      items: %Schema{
        type: :object,
        properties: %{
          id: %Schema{type: :integer},
          actor: %Schema{type: :string},
          action: %Schema{type: :string},
          entity_type: %Schema{type: :string},
          entity_id: %Schema{type: :string},
          changes: %Schema{type: :object},
          inserted_at: %Schema{type: :string, format: :date_time}
        }
      }
    })
  end

  defmodule DeliverySummary do
    OpenApiSpex.schema(%{
      title: "ManagerDeliverySummary",
      type: :object,
      description:
        "fired-event counts from the analytics copy; eventually consistent, and truncated to retention when the window reaches past it",
      properties: %{
        events: %Reference{"$ref": "#/components/schemas/ManagerEventCounts"},
        window: %Schema{
          type: :object,
          properties: %{
            from: %Schema{type: :string, format: :date_time},
            to: %Schema{type: :string, format: :date_time}
          }
        },
        truncated: %Schema{
          type: :boolean,
          description: "true when the window was clipped to the retention edge"
        },
        consistent: %Schema{
          type: :boolean,
          description: "always false: the analytics copy is eventually consistent"
        }
      }
    })
  end

  defmodule DeliveryBreakdown do
    OpenApiSpex.schema(%{
      title: "ManagerDeliveryBreakdown",
      type: :array,
      description: "per-campaign or per-ad fired-event counts",
      items: %Schema{
        type: :object,
        properties: %{
          campaign_id: %Schema{type: :string},
          ad_id: %Schema{type: :string},
          events: %Reference{"$ref": "#/components/schemas/ManagerEventCounts"},
          truncated: %Schema{type: :boolean},
          consistent: %Schema{type: :boolean}
        }
      }
    })
  end

  defmodule DeliverySeries do
    OpenApiSpex.schema(%{
      title: "ManagerDeliverySeries",
      type: :array,
      description: "one row per day in the window, dense (a quiet day is a zero, not a gap)",
      items: %Schema{
        type: :object,
        properties: %{
          day: %Schema{type: :string, format: :date},
          events: %Reference{"$ref": "#/components/schemas/ManagerEventCounts"},
          truncated: %Schema{type: :boolean},
          consistent: %Schema{type: :boolean}
        }
      }
    })
  end

  defmodule AccountList do
    OpenApiSpex.schema(%{
      title: "ManagerAccountList",
      type: :array,
      items: %Reference{"$ref": "#/components/schemas/ManagerAccount"}
    })
  end

  defmodule CampaignList do
    OpenApiSpex.schema(%{
      title: "ManagerCampaignList",
      type: :array,
      items: %Reference{"$ref": "#/components/schemas/ManagerCampaign"}
    })
  end

  defmodule CreativeList do
    OpenApiSpex.schema(%{
      title: "ManagerCreativeList",
      type: :array,
      items: %Reference{"$ref": "#/components/schemas/ManagerCreative"}
    })
  end

  defmodule AdList do
    OpenApiSpex.schema(%{
      title: "ManagerAdList",
      type: :array,
      items: %Reference{"$ref": "#/components/schemas/ManagerAd"}
    })
  end

  @doc "The schemas to merge into the API's components."
  def all_components do
    %{
      "ManagerAccount" => Account,
      "ManagerAccountCreate" => AccountCreate,
      "ManagerAccountUpdate" => AccountUpdate,
      "ManagerCampaign" => Campaign,
      "ManagerCampaignCreate" => CampaignCreate,
      "ManagerCampaignUpdate" => CampaignUpdate,
      "ManagerCreative" => Creative,
      "ManagerCreativeCreate" => CreativeCreate,
      "ManagerCreativeUpdate" => CreativeUpdate,
      "ManagerAd" => Ad,
      "ManagerAdCreate" => AdCreate,
      "ManagerAdUpdate" => AdUpdate,
      "ManagerAdBudget" => AdBudget,
      "ManagerAdBudgetSet" => AdBudgetSet,
      "ManagerError" => Error,
      "ManagerAuditList" => AuditList,
      "ManagerDeliverySummary" => DeliverySummary,
      "ManagerDeliveryBreakdown" => DeliveryBreakdown,
      "ManagerDeliverySeries" => DeliverySeries,
      "ManagerEventCounts" => EventCounts,
      "ManagerRates" => Rates,
      "ManagerMetricsSummary" => MetricsSummary,
      "ManagerMetricsBreakdown" => MetricsBreakdown,
      "ManagerMetricsSeries" => MetricsSeries,
      "ManagerAccountList" => AccountList,
      "ManagerCampaignList" => CampaignList,
      "ManagerCreativeList" => CreativeList,
      "ManagerAdList" => AdList
    }
  end
end
