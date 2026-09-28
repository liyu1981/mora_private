defmodule Mora.Recall.RuntimeParams do
  @moduledoc """
  Redis-backed knobs for the recall path.

  These are read on every serve, so they are kept out of compiled config and can be
  changed in a running system without a deploy.
  """

  alias Mora.Redix

  @prefix "mora:recall:"
  @default_max_results 1000

  @doc "Page size for the recall query."
  def key_recall_batch_size, do: "#{@prefix}batch_size"
  def get_recall_batch_size!, do: Redix.get_int!(key_recall_batch_size())

  def set_recall_batch_size(size) when is_integer(size),
    do: Redix.set(key_recall_batch_size(), size)

  @doc "Hard ceiling on how many candidates one request may recall."
  def key_recall_max_results, do: "#{@prefix}max_results"
  def set_recall_max_results(n) when is_integer(n), do: Redix.set(key_recall_max_results(), n)

  @doc """
  The recall result cap.

  Unlike `get_recall_batch_size!/0` this does not raise when the key is absent: a cap
  is a safety limit, and failing to serve because the limit was not configured would
  be worse than serving with a conservative default.
  """
  def get_recall_max_results do
    case Redix.get_int(key_recall_max_results()) do
      {:ok, n} when n > 0 -> n
      _ -> @default_max_results
    end
  end
end
