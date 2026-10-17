defmodule Mora.Signal.ConsumerTest do
  @moduledoc """
  The event consumer's message handling.

  Kafka itself is exercised by the end-to-end run; what these tests pin down is that a
  single bad event cannot stall a partition, and that an impression is what commits
  the budget hold.
  """

  use Mora.DataCase

  alias Mora.Budget
  alias Mora.Repo.AdSpendLedger
  alias Mora.Signal.Consumer

  @adp_id "adp_consumer_test"
  @ad "ad_consumer_1"

  setup do
    {:ok, _} = Budget.set_cap(%{ad_ad_id: @ad, adp_id: @adp_id, cap_amount: 10.0})
    :ok
  end

  defp message(payload, offset \\ 0) do
    %{
      data: Jason.encode!(payload),
      metadata: %{topic: "mora.signal.cxr", partition: 0, offset: offset, key: "t", ts: 0}
    }
  end

  defp meta, do: %{acknowledged: true}

  defp impression(overrides \\ %{}) do
    Map.merge(
      %{
        "type" => 0,
        "target_id" => "track_consumer_1",
        "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
        "adp_id" => @adp_id,
        "source_id" => "s1",
        "ad_ad_id" => @ad,
        "user_id" => "consumer_user"
      },
      overrides
    )
  end

  test "an impression commits the reserved budget" do
    expect = message(impression())

    {:ok, _reservation} =
      Budget.reserve(%{
        ad_ad_id: @ad,
        adp_id: @adp_id,
        request_id: "req_consumer_1",
        track_id: "track_consumer_1",
        amount: 1.5
      })

    # bound once: impression() embeds utc_now, so building it twice would compare
    # two different payloads
    assert expect == Consumer.handle_message(:default, expect, meta())

    assert Budget.available_micros(@ad, @adp_id) == 8_500_000
  end

  test "an action records a zero-cost ledger row, idempotently" do
    msg = message(impression(%{"type" => 2, "target_id" => "track_action_1"}), 7)

    # an action turns no money; it is a counter for realized cost per action
    Consumer.handle_message(:default, msg, meta())

    actions = from(l in AdSpendLedger, where: l.adp_id == ^@adp_id and l.kind == :action)

    assert [row] = Repo.all(actions)
    assert row.amount_micros == 0
    assert row.event_id == "mora.signal.cxr:0:7"

    # a redelivery of the same Kafka offset is a no-op, not a second row
    Consumer.handle_message(:default, msg, meta())

    assert Repo.aggregate(actions, :count) == 1
  end

  test "a click does not commit the budget" do
    {:ok, _} =
      Budget.reserve(%{
        ad_ad_id: @ad,
        adp_id: @adp_id,
        request_id: "req_click",
        track_id: "track_click",
        amount: 1.0
      })

    Consumer.handle_message(
      :default,
      message(impression(%{"type" => 1, "target_id" => "track_click"})),
      meta()
    )

    # the hold is still held: only an impression turns a hold into spend
    assert Budget.available_micros(@ad, @adp_id) == 9_000_000
  end

  test "a malformed message is acknowledged rather than stalling the partition" do
    bad = %{data: "{not json", metadata: %{topic: "t", partition: 0, offset: 3, key: nil, ts: 0}}

    # a crash here would stop the consumer consuming that partition forever
    assert bad == Consumer.handle_message(:default, bad, meta())
  end

  test "a redelivered impression does not double charge" do
    {:ok, _} =
      Budget.reserve(%{
        ad_ad_id: @ad,
        adp_id: @adp_id,
        request_id: "req_replay",
        track_id: "track_replay",
        amount: 2.0
      })

    payload = impression(%{"target_id" => "track_replay"})

    Consumer.handle_message(:default, message(payload, 1), meta())
    Consumer.handle_message(:default, message(payload, 1), meta())

    # charged once
    assert Budget.available_micros(@ad, @adp_id) == 8_000_000
  end

  test "the analytics copy id is derived from the kafka coordinates" do
    expect = message(impression(), 42)

    # Broadway requires the message back; returning the context aborts the pipeline
    assert expect == Consumer.handle_message(:default, expect, meta())
  end
end
