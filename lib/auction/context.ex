defmodule Mora.Auction.Context do
  alias Mora.Auction.BidCalculator
  alias Mora.Auction.Types
  alias Mora.Redix

  @spec genfn_bid(atom(), Types.bid()) :: (float() -> float())
  def genfn_bid(:cpa, %{id: id} = _bid) do
    %{ctr: system_ctr, cvr: system_cvr} = get_system_context(:ctrcvr)

    ctr =
      case Redix.get_float(get_key_bid_ctr(id)) do
        {:ok, ctr} -> ctr
        {:error, _} -> system_ctr
      end

    cvr =
      case Redix.get_float(get_key_bid_cvr(id)) do
        {:ok, cvr} -> cvr
        {:error, _} -> system_cvr
      end

    BidCalculator.genfn_cpa_to_cpm(ctr, cvr)
  end

  # OCPM is billed per impression but bids a target cost per action, so the
  # conversion to eCPM is CPA's; only the billing kind differs (see
  # `Mora.Measurement.Ad.kind_for/1`).
  def genfn_bid(:ocpm, bid), do: genfn_bid(:cpa, bid)

  def genfn_bid(:cpc, %{id: id} = _bid) do
    %{ctr: system_ctr} = get_system_context(:ctr)

    ctr =
      case Redix.get_float(get_key_bid_ctr(id)) do
        {:ok, ctr} -> ctr
        {:error, _} -> system_ctr
      end

    BidCalculator.genfn_cpc_to_cpm(ctr)
  end

  def genfn_bid(:adjustment, %{id: id} = _bid) do
    adjustment =
      case Redix.get_float(get_key_bid_adjustment(id)) do
        {:ok, adjustment} -> adjustment
        {:error, _} -> 1.0
      end

    BidCalculator.genfn_bid_adjustment(adjustment)
  end

  def set_bid_context(%{id: id, ctx: ctx}) when is_map(ctx) do
    if Map.has_key?(ctx, :ctr) do
      {:ok, _} = Redix.set(get_key_bid_ctr(id), ctx.ctr)
    end

    if Map.has_key?(ctx, :cvr) do
      {:ok, _} = Redix.set(get_key_bid_cvr(id), ctx.cvr)
    end

    if Map.has_key?(ctx, :adjustment) do
      {:ok, _} = Redix.set(get_key_bid_adjustment(id), ctx.adjustment)
    end

    {:ok, "OK"}
  end

  def get_system_context(:ctr) do
    system_ctr =
      case Redix.get_float(get_key_system_ctr()) do
        {:ok, ctr} -> ctr
        {:error, _} -> raise "System CTR not found"
      end

    %{ctr: system_ctr}
  end

  def get_system_context(:cvr) do
    system_cvr =
      case Redix.get_float(get_key_system_cvr()) do
        {:ok, cvr} -> cvr
        {:error, _} -> raise "System CVR not found"
      end

    %{cvr: system_cvr}
  end

  def get_system_context(:ctrcvr) do
    %{ctr: system_ctr} = get_system_context(:ctr)
    %{cvr: system_cvr} = get_system_context(:cvr)
    %{ctr: system_ctr, cvr: system_cvr}
  end

  def set_system_context(ctx) when is_map(ctx) do
    if Map.has_key?(ctx, :ctr) do
      {:ok, _} = Redix.set(get_key_system_ctr(), ctx.ctr)
    end

    if Map.has_key?(ctx, :cvr) do
      {:ok, _} = Redix.set(get_key_system_cvr(), ctx.cvr)
    end

    {:ok, "OK"}
  end

  def get_key_bid_adjustment(id), do: get_key(:bid_adjustment, id)
  def get_key_bid_ctr(id), do: get_key(:bid_ctr, id)
  def get_key_bid_cvr(id), do: get_key(:bid_cvr, id)
  def get_key_system_ctr, do: get_key(:system_ctr, "0")
  def get_key_system_cvr, do: get_key(:system_cvr, "0")

  def get_key(prefix, id) do
    "ae_#{prefix}_#{id}"
  end
end
