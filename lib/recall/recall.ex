defmodule Mora.Recall do
  alias Mora.Recall.Filters

  def get_ads(
        %{objective: objective, slots: slots, user_id: user_id, session_id: session_id} = _req
      ) do
    search_ads(objective, slots)
    |> Filters.AudienceFilter.filter(user_id, session_id)
  end

  defp search_ads(_objective, _slots) do
    []
  end
end
