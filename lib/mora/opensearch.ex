defmodule Mora.OpenSearch do
  @moduledoc """
  The OpenSearch cluster Mora recalls from.

  The ads index and its alias live in `Mora.Recall.GeneralAdsIndex`; this module is
  just the Snap client plus the handful of direct calls Mora needs (health, delete).
  """

  use Snap.Cluster, otp_app: :mora
end
