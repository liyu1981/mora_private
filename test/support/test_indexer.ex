defmodule Mora.TestIndexer do
  @moduledoc """
  Test double for `Mora.Recall.AdsIndexer`, wired in via the `:ads_indexer`
  application env that `Mora.Campaigns` reads (see `config/test.exs`).

  The default mode is `:noop`, so the whole management write path runs without an
  OpenSearch to talk to. A test that cares about the projection — that a pause
  re-projects the campaign's ads, that a projection failure rolls the write back —
  sets a mode for its process and asserts on the recorded calls:

      Mora.TestIndexer.mode(:record)
      on_exit(fn -> Mora.TestIndexer.mode(:noop) end)

  Modes:

    * `:noop` — succeed and record nothing (the default)
    * `:record` — succeed and remember every call, for asserting *which* ads were
      projected
    * `:fail` — return an error, so a test can pin the rollback-on-projection-failure
      behaviour
  """

  def reindex_ads(adp_id, ad_ids) do
    case mode() do
      :fail ->
        {:error, :opensearch_unreachable}

      :record ->
        Process.put(:mora_reindex_calls, calls() ++ [{adp_id, ad_ids}])
        {:ok, length(ad_ids)}

      _noop ->
        {:ok, length(ad_ids)}
    end
  end

  @doc "Sets the mode for the calling process. Tests share a process with the code under test."
  def mode(new_mode) when new_mode in [:noop, :record, :fail] do
    Process.put(:mora_reindex_mode, new_mode)
    :ok
  end

  @doc "The current process's mode."
  def mode, do: Process.get(:mora_reindex_mode, :noop)

  @doc "The calls seen in record mode, oldest first, as `{adp_id, ad_ids}` tuples."
  def calls, do: Process.get(:mora_reindex_calls, [])

  @doc "The ids from the most recent recorded call."
  def last_projected_ids do
    case Enum.reverse(calls()) do
      [] -> []
      [{_adp_id, ids} | _rest] -> ids
    end
  end

  @doc "Forgets recorded calls, so a test can assert on its own writes."
  def reset do
    Process.delete(:mora_reindex_calls)
    :ok
  end
end
