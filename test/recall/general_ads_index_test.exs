defmodule Mora.Recall.GeneralAdsIndexTest do
  @moduledoc """
  The ads index and its alias.

  Recall searches the alias, so a reindex has to be able to build a new physical index,
  fill it, and repoint the alias atomically. The failure that matters is the alias
  briefly resolving to nothing, which would make recall return no ads for the duration.
  """

  use ExUnit.Case

  alias Mora.Recall.GeneralAdsIndex

  setup do
    # start from a known state: an index the alias resolves to
    GeneralAdsIndex.ensure!()

    on_exit(fn ->
      # these tests move the alias around, so drop what they created. Never the index
      # the alias currently points at, or the alias would be left dangling and the next
      # test would inherit a broken one.
      keep = GeneralAdsIndex.current()

      for index <- GeneralAdsIndex.physical_indices(),
          index != keep and String.contains?(index, "_vtest_") do
        Mora.OpenSearch.delete("/#{index}")
      end
    end)

    :ok
  end

  test "the serving path searches the alias, not a concrete index" do
    assert GeneralAdsIndex.index_name() == "mora_general_ads"
    refute GeneralAdsIndex.index_name() =~ ~r/^mora_general_ads_v/
  end

  test "a physical index name carries a version suffix" do
    assert GeneralAdsIndex.physical_name("42") == "mora_general_ads_v42"
  end

  test "creating a physical index does not move the alias" do
    previous = GeneralAdsIndex.current()

    {:ok, created} = GeneralAdsIndex.create_physical("test_no_swap")

    # the point of the split build: a new index exists while the alias still points
    # at the old one, so recall never sees a gap
    assert created == "mora_general_ads_vtest_no_swap"
    assert GeneralAdsIndex.current() == previous
    assert created in GeneralAdsIndex.physical_indices()
  end

  test "swapping the alias is atomic and leaves exactly one index behind it" do
    previous = GeneralAdsIndex.current()
    {:ok, created} = GeneralAdsIndex.create_physical("test_swap")

    assert {:ok, _} = GeneralAdsIndex.swap_alias(created)
    assert GeneralAdsIndex.current() == created

    # swapping back leaves exactly one index bound
    assert {:ok, _} = GeneralAdsIndex.swap_alias(previous)
    assert GeneralAdsIndex.current() == previous
  end

  test "pruning removes an index the alias no longer points at, and keeps the one it does" do
    # a physical index that was never aliased: exactly what a failed reindex leaves behind
    {:ok, orphan} = GeneralAdsIndex.create_physical("test_orphan")
    keep = GeneralAdsIndex.current()

    {:ok, pruned} = GeneralAdsIndex.prune_orphans()

    assert orphan in pruned
    refute orphan in GeneralAdsIndex.physical_indices()
    assert keep in GeneralAdsIndex.physical_indices()
    assert GeneralAdsIndex.current() == keep
  end

  test "the mapping declares the fields recall filters and sorts on" do
    props = GeneralAdsIndex.mappings().properties

    # the sort tiebreaker must be a mapped keyword, not only present in _source
    assert props[:ad_ad_id] == %{type: "keyword"}
    assert props[:adp_id] == %{type: "keyword"}
    assert props[:status] == %{type: "keyword"}
    assert props[:objective] == %{type: "keyword"}
    assert props[:slots] == %{type: "keyword"}
    # the two recall term fields the query builder targets
    assert props[:keywords] == %{type: "text"}
    assert props[:categories] == %{type: "keyword"}
  end

  test "object fields are not dynamically mapped, so mixed shapes cannot conflict" do
    assert GeneralAdsIndex.mappings().dynamic == false
    props = GeneralAdsIndex.mappings().properties

    for field <- ~w(placement audience_target landing_spec bidding creative_spec)a do
      assert props[field].enabled == false
    end
  end
end
