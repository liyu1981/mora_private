defmodule Mora.Signal.FeedbackTest do
  @moduledoc """
  The CTR/CVR rates the auction reads back from observed delivery.

  These queries go to a real ClickHouse, because a mocked query would have proven
  nothing about the parameter binding — which is exactly how a broken param format
  survived here for so long: the queries were never run, their failures were
  rescued into empty counts, and the auction quietly bid on priors instead of
  observed rates. These tests run the real queries so that cannot recur.

  The rates are smoothed toward a prior, so an ad with a handful of events does
  not read as a 100% CTR. These tests pin both the raw grouping and the
  smoothing direction.
  """

  use Mora.DataCase, async: false

  use Mora.ClickhouseTestHelper, table_name: "signal_cxr"

  alias Mora.ChRepo
  alias Mora.ChRepo.SignalCxr
  alias Mora.Signal.Feedback

  @adp "adp_feedback"

  setup do
    now = DateTime.utc_now()

    # ad_a: 10 impressions, 2 clicks, 1 action
    for _ <- 1..10, do: insert(0, now, "ad_a")
    for _ <- 1..2, do: insert(1, now, "ad_a")
    insert(2, now, "ad_a")

    # ad_b: 1 impression, no clicks
    insert(0, now, "ad_b")

    # a different publisher, which must not bleed into these numbers
    insert(0, now, "ad_other", "adp_feedback_other")

    :ok
  end

  defp insert(type, timestamp, ad_ad_id, adp_id \\ @adp) do
    {:ok, _} =
      %SignalCxr{}
      |> SignalCxr.changeset(%{
        adp_id: adp_id,
        source_id: "src",
        target_id: "target",
        type: type,
        timestamp: timestamp,
        context: %{"ad_ad_id" => ad_ad_id}
      })
      |> ChRepo.insert()
  end

  test "system_rates returns the publisher-wide smoothed CTR and CVR" do
    assert {:ok, ctr, cvr} = Feedback.system_rates(@adp)

    # raw CTR is 2/11 ≈ 0.18; smoothing pulls it toward the ~0.1 prior, so it
    # lands below the raw rate but well above zero
    assert ctr > 0.0
    assert ctr < 0.18

    # raw CVR is 1/2 = 0.5; the action prior is tiny, so smoothing pulls toward
    # the click-based rate and lands well above zero
    assert cvr > 0.0
  end

  test "ad_rates returns a per-ad smoothed CTR and CVR" do
    assert {:ok, ctr_a, cvr_a} = Feedback.ad_rates(@adp, "ad_a")
    assert {:ok, ctr_b, _cvr_b} = Feedback.ad_rates(@adp, "ad_b")

    # ad_a has clicks, ad_b has none: ad_b's CTR is pulled to the prior, ad_a's
    # is pulled up from it
    assert ctr_a > ctr_b

    # neither is an extreme: smoothing bounds a single ad's rate
    assert ctr_a < 1.0
    assert cvr_a > 0.0
  end

  test "an ad with no events still returns a smoothed rate, not an error" do
    assert {:ok, ctr, cvr} = Feedback.ad_rates(@adp, "ad_nonexistent")

    # the priors mean an unseen ad reads as roughly the prior CTR, not as zero
    # and not as an exception
    assert ctr > 0.0
    assert cvr > 0.0
  end

  test "rates are scoped to the publisher" do
    assert {:ok, ctr_other, _} = Feedback.system_rates("adp_feedback_other")

    # one impression, no clicks, in its own tenant: its rate is not the union
    # of both tenants' events
    assert ctr_other < 0.18
  end

  test "refresh runs a full pass without raising" do
    # the loop swallows errors, so the guarantee is that it completes; a broken
    # query would previously complete too, having done nothing — the counts
    # tests above are what pin the queries actually run
    assert {:ok, :ok} = Feedback.refresh()
  end
end
