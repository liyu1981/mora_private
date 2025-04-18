defmodule Mora.Recall.Filters.AudienceFilter do
  alias Mora.Common.Expression

  alias Mora.Recall.UserContext

  require Logger

  def filter([ad | rest_ads], user_id, session_id) do
    case qualify_one(ad, user_id, session_id) do
      nil -> filter(rest_ads, user_id, session_id)
      a -> [a | filter(rest_ads, user_id, session_id)]
    end
  end

  def filter([], _user_id, _session_id) do
    []
  end

  def qualify_one(%{target_spec: target_spec} = ad, user_id, session_id) do
    user_context = UserContext.gen_context(:audience_filter, user_id, session_id)

    try do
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
  end

  def qualify_one(_ad, _user_id, _session_id) do
    nil
  end
end
