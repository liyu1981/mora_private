defmodule MoraApi.Controllers.Manager do
  @moduledoc """
  Shared plumbing for the ads-manager controllers.

  Three things every manager endpoint needs, done once:

    * the **tenant** comes from the token (`conn.assigns.mora_adp_id`), never from a
      parameter — see `Mora.Campaigns` for why that is not a detail
    * **errors map to statuses uniformly**: a missing entity and a cross-tenant
      entity are the same 404 (indistinguishable by design, so ids cannot be
      probed), validation failures are 422, a stale optimistic-concurrency write is
      409, and a failed re-projection is 503 — the write was rolled back, so the
      caller may retry
    * **serialization** turns schema structs into the stable string-keyed JSON the
      API promises, with timestamps as ISO8601 and enums as strings
  """

  import Plug.Conn
  import Phoenix.Controller

  alias MoraApi.Common.ApiUtil

  @doc "The authenticated publisher id. Manager routes run behind the auth plug."
  def tenant!(conn), do: conn |> ApiUtil.try_get_auth_params([:mora_adp_id]) |> hd()

  @doc """
  Who is making this request, for the audit trail.

  The token's `source_id`: it identifies the integration path, not a human,
  because the system has no user model. That is a stated limitation — the audit
  table exists so a real operator identity has somewhere to land when there is one.
  """
  def actor!(conn), do: "api:#{conn.assigns.mora_source_id}"

  @doc """
  Runs a create behind an optional idempotency key.

  `fun` returns `{:ok, data, status}` or an error tuple; this function does the
  rendering as well as the guard, so the stored replay is exactly the response
  the first caller got. A client that sends an `Idempotency-Key` header gets the
  Mora.Idempotency guarantee: the first request wins, a retry replays the original
  response (with `x-mora-idempotent-replay`), and an in-flight duplicate is told to
  wait. Without the header the create runs as-is — the guard is opt-in, because a
  client that sends no key has given us nothing to guard with.

  The key is scoped to the tenant, so one publisher's key can never replay another's
  response. A failed create releases the key, so the retry can actually create.
  """
  def idempotent_create(conn, kind, fun) do
    case create_key(conn, kind) do
      nil ->
        render_result(conn, kind, fun.())

      request_key ->
        case Mora.Idempotency.claim(request_key) do
          {:replay, response} ->
            conn
            |> put_resp_header("x-mora-idempotent-replay", "true")
            |> put_status(:ok)
            |> json(response)

          {:in_flight, _retry_after} ->
            conn
            |> put_resp_header("retry-after", "1")
            |> put_status(:conflict)
            |> json(%{error: "an identical request is already in progress"})

          {:fresh, token} ->
            case fun.() do
              {:ok, data, _status} = result ->
                # the replay is exactly what the first caller got
                Mora.Idempotency.complete(request_key, token, %{data: data})
                render_result(conn, kind, result)

              {:error, _reason} = error ->
                # a failed create must not be replayed as a success; the retry
                # gets a fresh claim and a real attempt
                Mora.Idempotency.release(request_key, token)
                render_result(conn, kind, error)
            end
        end
    end
  end

  # A created resource's address, derived from the entity kind: account →
  # /api/v1/accounts/:id, campaign → /api/v1/campaigns/:id, and so on.
  # Set on success only, for both the keyed and unkeyed paths.
  defp render_result(conn, kind, {:ok, data, status}) do
    conn
    |> with_location(kind, data)
    |> put_status(status)
    |> json(%{data: data})
  end

  defp render_result(conn, _kind, {:error, reason}), do: respond(conn, {:error, reason})

  defp with_location(conn, kind, %{"id" => id}) when is_binary(id) do
    put_resp_header(conn, "location", "/api/v1/#{kind}s/#{id}")
  end

  defp with_location(conn, _kind, _data), do: conn

  defp create_key(conn, kind) do
    case get_req_header(conn, "idempotency-key") do
      [key] when is_binary(key) and byte_size(key) > 0 ->
        "manager:#{tenant!(conn)}:#{kind}:#{key}"

      _ ->
        nil
    end
  end

  @doc """
  Renders a `Mora.Campaigns` / `Mora.Manager.Report` result.

  Unknown error tuples fall through to a 500 with the reason logged, never with the
  reason in the body: an internal detail in a response is a gift to an attacker and
  a version lock-in for the client.
  """
  @spec respond(Plug.Conn.t(), {:ok, term()} | {:error, term()}, keyword()) :: Plug.Conn.t()
  def respond(conn, result, opts \\ [])

  def respond(conn, {:ok, result}, opts) do
    conn
    |> put_status(Keyword.get(opts, :status, :ok))
    |> json(%{data: result})
  end

  def respond(conn, {:error, reason}, _opts) do
    case error_response(reason) do
      {status, body} ->
        conn
        |> put_status(status)
        |> json(body)

      :unknown ->
        require Logger

        Logger.error("Ads manager error: #{inspect(reason)}")

        conn
        |> put_status(:internal_server_error)
        |> json(%{error: "internal server error"})
    end
  end

  @doc "The error-tuple → HTTP mapping, exposed for tests."
  def error_response(:not_found), do: {404, %{error: "not found"}}

  def error_response(:stale),
    do: {409, %{error: "the entity was modified by another request; re-read it and retry"}}

  def error_response(:invalid_transition),
    do: {409, %{error: "the requested status change is not allowed from the current status"}}

  def error_response(:index_failed) do
    {503,
     %{
       error:
         "the change was rolled back because the ads index could not be updated; retry, or run mix mora.index_ads if the problem persists"
     }}
  end

  def error_response({:validation, message}) when is_binary(message) do
    {422, %{error: message}}
  end

  def error_response({:invalid_window, message}) when is_binary(message) do
    {422, %{error: message}}
  end

  def error_response({:unknown_account, id}),
    do: {422, %{error: "no such account for this publisher: #{id}"}}

  def error_response({:unknown_campaign, id}),
    do: {422, %{error: "no such campaign for this publisher: #{id}"}}

  def error_response({:unknown_creative, id}),
    do: {422, %{error: "no such creative for this publisher: #{id}"}}

  def error_response(%Ecto.Changeset{} = changeset) do
    {422, %{error: "validation failed", details: translate_errors(changeset)}}
  end

  def error_response(_reason), do: :unknown

  # Adapted from the Phoenix generator's helper: %{count: 3} should read as a
  # sentence, not as interpolation soup.
  defp translate_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end

  ## Serialization

  @doc """
  JSON views of the managed entities.

  Four clauses, one per schema; each pins the string-keyed shape the API promises.
  """
  def render_entity(entity)

  def render_entity(%Mora.Repo.AdAccount{} = a) do
    %{
      "id" => a.ad_account_id,
      "name" => a.name,
      "status" => to_string(a.status),
      "currency" => a.currency,
      "timezone" => a.timezone,
      "inserted_at" => iso(a.inserted_at),
      "updated_at" => iso(a.updated_at)
    }
  end

  def render_entity(%Mora.Repo.AdCampaign{} = c) do
    %{
      "id" => c.ad_campaign_id,
      "account_id" => c.ad_account_id,
      "name" => c.name,
      "objective" => c.objective,
      "status" => to_string(c.status),
      "placement" => c.placement,
      "audience_target" => c.audience_target,
      "inserted_at" => iso(c.inserted_at),
      "updated_at" => iso(c.updated_at)
    }
  end

  def render_entity(%Mora.Repo.AdCreative{} = c) do
    %{
      "id" => c.ad_creative_id,
      "account_id" => c.ad_account_id,
      "name" => c.name,
      "status" => to_string(c.status),
      "format" => to_string(c.format),
      "creative_spec" => c.creative_spec,
      "inserted_at" => iso(c.inserted_at),
      "updated_at" => iso(c.updated_at)
    }
  end

  def render_entity(%Mora.Repo.AdAd{} = a) do
    %{
      "id" => a.ad_ad_id,
      "campaign_id" => a.cid,
      "creative_id" => a.creative_id,
      "status" => to_string(a.status),
      "cost_model" => to_string(a.cost_model),
      "landing_spec" => a.landing_spec,
      "budget" => a.budget,
      "schedule" => a.schedule,
      "inserted_at" => iso(a.inserted_at),
      "updated_at" => iso(a.updated_at)
    }
  end

  @doc "JSON view of an ad's budget position."
  def render_budget(budget) do
    %{
      "ad_id" => budget.ad.ad_ad_id,
      "day" => Date.to_iso8601(budget.day),
      "currency" => budget.currency,
      "controlled" => budget.controlled?,
      "cap_micros" => budget.cap_micros,
      "spent_micros" => budget.spent_micros,
      "reserved_micros" => budget.reserved_micros,
      "available_micros" => budget.available_micros,
      # floats for convenience; the micros above are the exact values
      "cap" => micros_to_amount(budget.cap_micros),
      "spent" => micros_to_amount(budget.spent_micros),
      "reserved" => micros_to_amount(budget.reserved_micros),
      "available" => micros_to_amount(budget.available_micros)
    }
  end

  defp micros_to_amount(nil), do: nil
  defp micros_to_amount(micros), do: Mora.Budget.to_amount(micros)

  defp iso(%NaiveDateTime{} = t), do: NaiveDateTime.to_iso8601(t)
  defp iso(%DateTime{} = t), do: DateTime.to_iso8601(t)
  defp iso(_other), do: nil
end
