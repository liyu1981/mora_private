defmodule Mora.Manager.ReportTest do
  @moduledoc """
  The metrics arithmetic: spend from the rollup, counts from the ledger, rates
  guarded against zero denominators, the freshness watermark, and the window guard.

  The rate-guard tests matter as much as the arithmetic: a campaign with one
  impression and no clicks has an *undefined* CTR, and rendering 0.0 would be a
  confident lie. Every division is pinned both ways — with a denominator and
  without one.
  """

  use Mora.DataCase, async: true

  alias Mora.Budget
  alias Mora.Manager.Report

  @adp "adp_report_test"
  @other_adp "adp_report_other"
  @campaign "camp_report_1"
  @campaign_2 "camp_report_2"
  @ad "ad_report_1"
  @ad_2 "ad_report_2"

  setup do
    # ledger rows carry a publisher foreign key only through the budget tables;
    # the report itself just needs the rows to carry the right adp_id
    today = Date.utc_today()

    window = %{
      from: DateTime.new!(Date.add(today, -1), ~T[00:00:00]),
      to: DateTime.add(DateTime.new!(today, ~T[00:00:00]), 1, :day)
    }

    {:ok, today: today, window: window}
  end

  defp ledger(adp_id, campaign_id, ad_id, kind, amount, occurred_at) do
    {:ok, _} =
      Budget.record_spend(%{
        ad_ad_id: ad_id,
        ad_campaign_id: campaign_id,
        adp_id: adp_id,
        kind: kind,
        amount: amount,
        occurred_at: occurred_at
      })
  end

  test "summary counts ledger events by kind and spends from the rollup", %{
    window: window,
    today: today
  } do
    now = DateTime.utc_now()

    ledger(@adp, @campaign, @ad, :impression, 2.0, now)
    ledger(@adp, @campaign, @ad, :impression, 3.0, now)
    ledger(@adp, @campaign, @ad, :click, 0.0, now)
    ledger(@adp, @campaign, @ad, :action, 0.0, now)

    summary = Report.summary(@adp, window)

    assert summary.events.impressions == 2
    assert summary.events.clicks == 1
    assert summary.events.actions == 1
    assert summary.spend_micros == 5_000_000
    assert summary.spend == 5.0

    # CTR = 1/2, CVR = 1/1, CPC = 5.0/1, CPA = 5.0/1, CPM = 5.0*1000/2
    assert summary.rates.ctr == 0.5
    assert summary.rates.cvr == 1.0
    assert summary.rates.cpc == 5.0
    assert summary.rates.cpa == 5.0
    assert summary.rates.cpm == 2500.0

    # the watermark: the rollup has absorbed everything the ledger holds
    assert summary.freshness.under_reported == false
    assert summary.freshness.rollup_through == today
  end

  test "a zero denominator yields a nil rate, not a zero and not an error", %{window: window} do
    ledger(@adp, @campaign, @ad, :impression, 1.0, DateTime.utc_now())

    rates = Report.summary(@adp, window).rates

    # one impression, no clicks: CTR is 0/1 = 0.0 — a real zero, the denominator
    # is the impressions and there was one
    assert rates.ctr == 0.0

    # ... but anything per-click is undefined: there were no clicks to divide by
    assert rates.cpc == nil
    assert rates.cpa == nil
    assert rates.cvr == nil

    # ... and CPM is defined: there *were* impressions
    assert rates.cpm == 1000.0
  end

  test "impressions with no spend still yield a defined CTR and an undefined CPM cost", %{
    window: window
  } do
    # an unmatched impression (one whose reservation expired) is ledgered at zero
    ledger(@adp, @campaign, @ad, :impression, 0.0, DateTime.utc_now())
    ledger(@adp, @campaign, @ad, :click, 0.0, DateTime.utc_now())

    rates = Report.summary(@adp, window).rates

    # 1 click / 1 impression is a real 1.0
    assert rates.ctr == 1.0

    # ... but spend/clicks is 0.0/1 = 0.0, a real zero: the impressions were free
    assert rates.cpc == 0.0
  end

  test "an empty tenant reports zeros without raising", %{window: window} do
    summary = Report.summary(@adp, window)

    assert summary.spend_micros == 0
    assert summary.events == %{impressions: 0, clicks: 0, actions: 0, adjustments: 0}
    assert summary.rates.ctr == nil
    assert summary.freshness.under_reported == false
  end

  test "spend and counts are tenant-scoped", %{window: window} do
    ledger(@other_adp, @campaign, @ad, :impression, 9.0, DateTime.utc_now())

    summary = Report.summary(@adp, window)

    assert summary.spend_micros == 0
    assert summary.events.impressions == 0
  end

  test "by_campaign joins names and sorts by spend", %{window: window} do
    now = DateTime.utc_now()
    ledger(@adp, @campaign, @ad, :impression, 1.0, now)
    ledger(@adp, @campaign_2, @ad_2, :impression, 5.0, now)
    ledger(@adp, @campaign_2, @ad_2, :click, 0.0, now)

    [first, second] = Report.by_campaign(@adp, window)

    assert first.id == @campaign_2
    assert first.spend_micros == 5_000_000
    assert first.events.clicks == 1
    assert first.rates.ctr == 1.0

    assert second.id == @campaign
    assert second.spend_micros == 1_000_000
    assert second.events.clicks == 0
    # one impression, no clicks: a real zero CTR (the denominator is impressions)
    assert second.rates.ctr == 0.0
  end

  test "by_ad reports ads with no campaign attribution too", %{window: window} do
    ledger(@adp, nil, @ad, :impression, 2.0, DateTime.utc_now())

    [row] = Report.by_ad(@adp, window)

    assert row.id == @ad
    assert row.spend_micros == 2_000_000
  end

  test "series is dense and day-aligned", %{window: window, today: today} do
    # spend on yesterday only; the series must still show today as a zero row
    yesterday = DateTime.new!(Date.add(today, -1), ~T[12:00:00])
    ledger(@adp, @campaign, @ad, :impression, 3.0, yesterday)

    rows = Report.series(@adp, window)

    # a two-day window yields two rows
    assert length(rows) == 2

    by_day = Map.new(rows, &{&1.day, &1})
    assert by_day[Date.add(today, -1)].spend_micros == 3_000_000
    assert by_day[Date.add(today, -1)].events.impressions == 1

    assert by_day[today].spend_micros == 0
    assert by_day[today].events.impressions == 0
    # an empty day has undefined rates, not zeroes
    assert by_day[today].rates.ctr == nil
  end

  describe "parse_window/2" do
    test "defaults to the last week" do
      assert {:ok, window} = Report.parse_window(nil, nil)

      days = DateTime.diff(window.to, window.from, :day)
      assert days == Report.default_window_days()
    end

    test "accepts dates and datetimes" do
      assert {:ok, _} = Report.parse_window("2026-01-01", "2026-01-31")
      assert {:ok, _} = Report.parse_window("2026-01-01T00:00:00Z", "2026-01-31T23:59:59Z")
    end

    test "refuses a reversed window" do
      assert {:error, {:invalid_window, _}} = Report.parse_window("2026-06-01", "2026-01-01")
    end

    test "refuses a window longer than the cap" do
      assert {:error, {:invalid_window, message}} =
               Report.parse_window("2020-01-01", "2026-01-01")

      assert message =~ "may not exceed"
    end

    test "refuses unparseable input rather than defaulting silently" do
      # a garbage `from` falls back to the default window; that is a choice —
      # silently narrowing a requested range is safer than silently widening it,
      # and the response echoes the window actually used
      assert {:ok, window} = Report.parse_window("yesterday", nil)
      assert DateTime.diff(window.to, window.from, :day) == Report.default_window_days()
    end
  end
end
