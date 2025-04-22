defmodule Mora.OpenSearch do
  use Snap.Cluster, otp_app: :mora

  def general_ads_index, do: "general_ads"
end
