defmodule Mora.TrackingTest do
  use ExUnit.Case, async: true

  alias Mora.Tracking

  @params %{
    "adp_id" => "adp1",
    "source_id" => "web",
    "target_id" => "track123",
    "type" => "0",
    "timestamp" => "2024-01-01T00:00:00Z"
  }

  test "sign/verify round-trips" do
    sig = Tracking.sign(@params)

    assert is_binary(sig)
    assert Tracking.verify(@params, sig)
  end

  test "a tampered target id does not verify" do
    sig = Tracking.sign(@params)

    refute Tracking.verify(%{@params | "target_id" => "other"}, sig)
  end

  test "a tampered publisher does not verify" do
    sig = Tracking.sign(@params)

    refute Tracking.verify(%{@params | "adp_id" => "someone_else"}, sig)
  end

  test "an elevated event type does not verify" do
    # changing impression (0) to action (2) must invalidate the signature
    sig = Tracking.sign(@params)

    refute Tracking.verify(%{@params | "type" => "2"}, sig)
  end

  test "a missing or malformed signature never verifies" do
    refute Tracking.verify(@params, nil)
    refute Tracking.verify(@params, "")
    refute Tracking.verify(@params, "not-a-signature")
  end

  test "extra unsigned params are ignored" do
    # user_id / session_id are not part of the signature
    sig = Tracking.sign(@params)

    assert Tracking.verify(Map.put(@params, "user_id", "u1"), sig)
  end

  test "canonical/1 is independent of map ordering" do
    shuffled = %{
      "type" => "0",
      "adp_id" => "adp1",
      "timestamp" => "2024-01-01T00:00:00Z",
      "target_id" => "track123",
      "source_id" => "web"
    }

    assert Tracking.sign(shuffled) == Tracking.sign(@params)
  end
end
