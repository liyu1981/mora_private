defmodule Mora.Recall.AudienceFilter do
  alias Mora.Common.Expression

  alias Mora.Recall.AudienceUserContext

  require Logger

  def filter([ad | rest_ads], adp_id, user_id, session_id) do
    case qualify_one(ad, adp_id, user_id, session_id) do
      nil -> filter(rest_ads, adp_id, user_id, session_id)
      a -> [a | filter(rest_ads, adp_id, user_id, session_id)]
    end
  end

  def filter([], _adp_id, _user_id, _session_id) do
    []
  end

  def qualify_one(ad, adp_id, user_id, session_id) do
    target_spec = target_spec(ad)

    # No targeting means the ad is eligible for everyone. Without this an ad with an
    # absent `audience_target` would fall through to the catch-all clause and be
    # dropped, silently emptying every untargeted campaign.
    if target_spec in [:all, nil] do
      ad
    else
      user_context =
        AudienceUserContext.gen_context(
          :audience_filter,
          adp_id,
          user_id,
          session_id,
          target_spec
        )

      if Expression.eval(target_spec, user_context) do
        ad
      else
        nil
      end
    end
  rescue
    e in ArgumentError ->
      # Log or handle specific error
      Logger.warning("Expression eval failed for ad #{inspect(ad)}: #{Exception.message(e)}")
      nil
  end

  defp target_spec(%{target_spec: target_spec}), do: target_spec
  defp target_spec(%{"audience_target" => target_spec}), do: target_spec
  defp target_spec(_ad), do: :all
end
