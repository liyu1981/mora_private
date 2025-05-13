defmodule Mora.Recall.RuntimeParams do
  alias Mora.Redix

  @prefix "mora:recall:"

  def key_recall_batch_size, do: "#{@prefix}batch_size"
  def get_recall_batch_size!, do: Redix.get_int!(key_recall_batch_size())

  def set_recall_batch_size(size) when is_integer(size),
    do: Redix.set(key_recall_batch_size(), size)
end
