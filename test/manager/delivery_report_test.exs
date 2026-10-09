defmodule Mora.Manager.DeliveryReportTest do
  @moduledoc """
  The ClickHouse-backed delivery metrics: fired-event counts grouped by campaign
  and ad, the daily series, the retention truncation, and the honest degradation
  when the analytics store is not on this node.

  These run against a real ClickHouse (the analytics copy is the whole point —
  a mocked query would prove nothing about the grouping or the time filter). The
  `Mora.ClickhouseTestHelper` truncates `signal_cxr` around each test.

  The distinction that matters: these numbers are what was *fired*, eventually
  consistent, and every response says so. The ledger-backed `Mora.Manager.Report`
  is what was *billed*. These tests pin that the delivery report never claims
  consistency it does not have.
  """

  use Mora.DataCase, async: false

  # the ClickHouse sandbox + truncate, per the repo's convention
  use Mora.ClickhouseTestHelper, table_name: "signal_cxr"

  alias Mora.ChRepo
  alias Mora.ChRepo.SignalCxr
  alias Mora.Manager.DeliveryReport

  @adp "adp_delivery"

  setup do
    now = DateTime.utc_now()

    # three events for one campaign/ad, one for another campaign, one
    # unattributed, and one outside the window
    insert_event(@adp, 0, now, %{"ad_campaign_id" => "camp_a", "ad_ad_id" => "ad_a"})
    insert_event(@adp, 1, now, %{"ad_campaign_id" => "camp_a", "ad_ad_id" => "ad_a"})
    insert_event(@adp, 0, now, %{"ad_campaign_id" => "camp_a", "ad_ad_id" => "ad_a"})
    insert_event(@adp, 2, now, %{"ad_campaign_id" => "camp_b", "ad_ad_id" => "ad_b"})
    insert_event(@adp, 0, now, %{})
    # an event from an hour ago, inside any sensible window
    insert_event(@adp, 0, DateTime.add(now, -3600, :second), %{
      "ad_campaign_id" => "camp_a",
      "ad_ad_id" => "ad_a"
    })

    # an event from 200 days ago: beyond the 180-day retention
    insert_event(@adp, 0, DateTime.add(now, -200 * 86_400, :second), %{
      "ad_campaign_id" => "camp_a",
      "ad_ad_id" => "ad_a"
    })

    :ok
  end

  defp insert_event(adp_id, type, timestamp, context) do
    {:ok, _} =
      %SignalCxr{}
      |> SignalCxr.changeset(%{
        adp_id: adp_id,
        source_id: "src",
        target_id: "target",
        type: type,
        timestamp: timestamp,
        context: context
      })
      |> ChRepo.insert()
  end

  defp window(days_ago \\ 1) do
    now = DateTime.utc_now()
    %{from: DateTime.add(now, -days_ago * 86_400, :second), to: DateTime.add(now, 3600, :second)}
  end

  test "summary counts fired events for the tenant" do
    assert {:ok, summary} = DeliveryReport.summary(@adp, window())

    # four impressions in window (the 200-day-old one is outside it), one click,
    # one action
    assert summary.events.impressions == 4
    assert summary.events.clicks == 1
    assert summary.events.actions == 1
  end

  test "the report is marked eventually consistent, never as fact" do
    assert {:ok, summary} = DeliveryReport.summary(@adp, window())
    assert summary.consistent == false
  end

  test "an over-long window is truncated to retention and the truncation is reported" do
    # reaching back 200 days: the report clips to the 180-day edge and says so
    assert {:ok, summary} = DeliveryReport.summary(@adp, window(200))
    assert summary.truncated == true

    # the clipped window excludes the 200-day-old event — without truncation it
    # would be 5 — and the flag tells the operator why the count is what it is
    assert summary.events.impressions == 4
  end

  test "a normal window is not marked truncated" do
    assert {:ok, summary} = DeliveryReport.summary(@adp, window(1))
    assert summary.truncated == false
  end

  test "by_campaign groups by the campaign in the event context" do
    assert {:ok, rows} = DeliveryReport.by_campaign(@adp, window())

    by_id = Map.new(rows, &{&1.campaign_id, &1.events})

    assert by_id["camp_a"].impressions == 3
    assert by_id["camp_a"].clicks == 1
    assert by_id["camp_b"].actions == 1

    # the unattributed event is visible under the empty key, not dropped
    assert by_id[""].impressions == 1
  end

  test "by_ad groups by the ad in the event context" do
    assert {:ok, rows} = DeliveryReport.by_ad(@adp, window())

    by_id = Map.new(rows, &{&1.ad_id, &1.events})

    assert by_id["ad_a"].impressions == 3
    assert by_id["ad_a"].clicks == 1
    assert by_id["ad_b"].actions == 1
  end

  test "series is dense: a quiet day is a zero row, not a gap" do
    assert {:ok, rows} = DeliveryReport.series(@adp, window(3))

    # a window reaching 3 days back spans 4 calendar days (three days ago
    # through today); every one is present
    assert length(rows) == 4

    # the days with events sum to the in-window impressions
    total = rows |> Enum.map(& &1.events.impressions) |> Enum.sum()
    assert total == 4

    # and the quiet days are explicit zeros, not absent rows
    assert Enum.any?(rows, &(&1.events.impressions == 0))
    assert Enum.all?(rows, &(&1.consistent == false))
  end

  test "a tenant with no events reports zeroes rather than raising" do
    assert {:ok, summary} = DeliveryReport.summary("adp_no_events", window())

    assert summary.events == %{impressions: 0, clicks: 0, actions: 0}
  end

  test "delivery is scoped to the publisher" do
    insert_event("adp_other_delivery", 0, DateTime.utc_now(), %{"ad_campaign_id" => "camp_x"})

    assert {:ok, summary} = DeliveryReport.summary(@adp, window())
    assert summary.events.impressions == 4

    assert {:ok, other} = DeliveryReport.summary("adp_other_delivery", window())
    assert other.events.impressions == 1
  end
end
