defmodule MoraApi.Common.ApiUtil do
  def try_get_auth_params(%{assigns: assigns} = _conn, keys) do
    Enum.map(keys, fn key -> Map.fetch!(assigns, key) end)
  end
end
