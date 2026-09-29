defmodule Mora.Signal.EventTest do
  @moduledoc """
  The tracking event wire contract.

  These tests exist because the field names are a cross-module wire contract and a
  mismatch is silent: a wrong name drops an impression or — worst — attributes a
  budget charge to the wrong advertiser. The guard is that `Mora.Render` builds the
  event, `MoraApi.Controllers.Event` re-validates it, and `Mora.Signal.Consumer` reads
  it, all through these same names.
  """

  use ExUnit.Case

  alias Mora.Signal.Event

  @complete %{
    adp_id: "adp1",
    source_id: "s1",
    ad_ad_id: "ad1",
    ad_campaign_id: "c1",
    slot_id: "slot1",
    request_id: "r1",
    target_id: "t1",
    user_id: "u1",
    session_id: "ss1",
    type: 0,
    timestamp: "2026-01-01T00:00:00Z"
  }

  test "the wire name is target_id, matching the SignalCxr column and the pixel param" do
    # a regression guard: these three read the same name, and a drift between them
    # silently misattributes the event
    assert "target_id" in Event.fields()
    assert "target_id" in Event.required_fields()
  end

  test "build produces the wire field names, dropping blanks" do
    built = Event.build(Map.put(@complete, :user_id, ""))

    assert Map.has_key?(built, "adp_id")
    assert Map.has_key?(built, "ad_ad_id")
    assert built["target_id"] == "t1"
    # a blank is dropped, not sent as an empty string
    refute Map.has_key?(built, "user_id")
  end

  test "build accepts string-keyed input as well as atom-keyed" do
    built = Event.build(%{"adp_id" => "adp1", "target_id" => "t1"})

    assert built["adp_id"] == "adp1"
    assert built["target_id"] == "t1"
  end

  test "a complete event is valid" do
    assert Event.valid?(Event.build(@complete))
  end

  test "an event missing a required field is invalid" do
    complete = Event.build(@complete)
    assert Event.valid?(complete)

    for field <- Event.required_fields() do
      refute Event.valid?(Map.delete(complete, field)),
             "expected an event without #{field} to be invalid"
    end
  end

  test "get/2 reads a field and tolerates anything" do
    event = Event.build(@complete)

    assert Event.get(event, "adp_id") == "adp1"
    assert Event.get(event, "nope") == nil
    assert Event.get(%{}, "adp_id") == nil
  end

  test "the render-built event satisfies the contract" do
    # Mora.Render builds through here, so the URL and the consumer cannot drift
    rendered =
      Mora.Render.render(
        %{
          id: "req1",
          adp_id: "adp_dev",
          user_id: "u1",
          session_id: "ss1",
          auction_results: %{
            req_id: "req1",
            winning_bids: [
              %{
                bid: %{id: "ad1", ad: %{ad_campaign_id: "c1", placement: %{slot_id: "slot1"}}},
                cost: 1.0,
                track_id: "t1"
              }
            ]
          }
        },
        source_id: "s1"
      )

    query =
      rendered["ads"]
      |> hd()
      |> get_in(["track", "impression_url"])
      |> URI.parse()
      |> Map.get(:query)
      |> URI.decode_query()

    # every field the consumer and the budget need is present and signed
    for field <- Event.required_fields() do
      assert Map.has_key?(query, field), "missing #{field} in the tracking URL"
    end

    assert query["ad_ad_id"] == "ad1"
    assert query["sig"]
  end
end
