defmodule Mora.AuctionEngine.ContextTest do
  use ExUnit.Case

  alias Mora.AuctionEngine.Context
  alias Mora.Redix

  setup do
    Redix.command(["FLUSHDB"])
    :ok
  end

  @id1 "CgImZdncxoVV_oyt8HjDq"

  test "system context" do
    assert_raise(RuntimeError, fn -> Context.get_system_context(:ctrcvr) end)

    res = Context.set_system_context(%{ctr: 0.0005})
    assert res == {:ok, "OK"}

    res = Context.set_system_context(%{cvr: 0.0001})
    assert res == {:ok, "OK"}

    res = Context.set_system_context(%{ctr: 0.0005, cvr: 0.0001})
    assert res == {:ok, "OK"}

    res = Context.get_system_context(:ctr)
    assert res == %{ctr: 0.0005}

    res = Context.get_system_context(:cvr)
    assert res == %{cvr: 0.0001}

    res = Context.get_system_context(:ctrcvr)
    assert res == %{ctr: 0.0005, cvr: 0.0001}
  end

  test "bid context" do
    {:ok, "OK"} = Context.set_system_context(%{ctr: 0.0005, cvr: 0.0001})

    res = Context.get_system_context(:ctrcvr)
    assert res == %{ctr: 0.0005, cvr: 0.0001}

    bid = %{
      id: @id1,
      bid_value: %{type: :cpc, value: 0.05}
    }

    resfn = Context.genfn_bid(:cpc, bid)
    assert(resfn.(0.05) == 0.05 / 0.0005)

    bid = %{
      id: @id1,
      bid_value: %{type: :cpa, value: 0.05}
    }

    resfn = Context.genfn_bid(:cpa, bid)
    assert(resfn.(0.05) == 0.05 / 0.0005 / 0.0001)

    {:ok, "OK"} = Context.set_bid_context(%{id: @id1, ctx: %{ctr: 0.01, cvr: 0.05}})

    bid = %{
      id: @id1,
      bid_value: %{type: :cpc, value: 0.05}
    }

    resfn = Context.genfn_bid(:cpc, bid)
    assert(resfn.(0.05) == 0.05 / 0.01)

    bid = %{
      id: @id1,
      bid_value: %{type: :cpa, value: 0.05}
    }

    resfn = Context.genfn_bid(:cpa, bid)
    assert(resfn.(0.05) == 0.05 / 0.01 / 0.05)

    {:ok, "OK"} = Context.set_bid_context(%{id: @id1, ctx: %{ctr: 0.0005}})

    bid = %{
      id: @id1,
      bid_value: %{type: :cpc, value: 0.05}
    }

    resfn = Context.genfn_bid(:cpc, bid)
    assert(resfn.(0.05) == 0.05 / 0.0005)

    {:ok, "OK"} = Context.set_bid_context(%{id: @id1, ctx: %{cvr: 0.000001}})

    bid = %{
      id: @id1,
      bid_value: %{type: :cpa, value: 0.05}
    }

    resfn = Context.genfn_bid(:cpa, bid)
    assert(resfn.(0.05) == 0.05 / 0.0005 / 0.000001)

    {:ok, "OK"} = Context.set_bid_context(%{id: @id1, ctx: %{adjustment: 1.1}})

    bid = %{
      id: @id1,
      bid_value: %{type: :cpm, value: 0.05}
    }

    resfn = Context.genfn_bid(:adjustment, bid)
    assert(resfn.(0.05) == 0.05 * 1.1)
  end
end
