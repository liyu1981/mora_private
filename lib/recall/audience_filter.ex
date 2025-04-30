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

  def qualify_one(%{target_spec: target_spec} = ad, adp_id, user_id, session_id) do
    user_context =
      AudienceUserContext.gen_context(:audience_filter, adp_id, user_id, session_id, target_spec)

    if Expression.eval(target_spec, user_context) do
      ad
    else
      nil
    end
  rescue
    e in ArgumentError ->
      # Log or handle specific error
      Logger.warning("Expression eval failed for ad #{inspect(ad)}: #{Exception.message(e)}")
      nil
  end

  def qualify_one(_ad, _user_id, _session_id) do
    nil
  end
end
