defmodule Mora.Repo.AdUserSegment do
  @moduledoc """
  A user's membership in a first-party audience segment.

  Segments are not columns: a user belongs to an arbitrary, changing set of them, so
  membership is its own table keyed by `(adp_id, user_id, segment_id)`. An optional
  `expires_at` lets a membership lapse without a cleanup job; a `nil` expiry is a
  permanent membership until it is removed.

  The `segment_id` is opaque to Mora — a customer list, an interest, an in-market
  name — so no registry table is needed until there is something to register.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key false
  schema "ad_user_segment" do
    field :adp_id, :string, primary_key: true
    field :user_id, :string, primary_key: true
    field :segment_id, :string, primary_key: true
    field :expires_at, :utc_datetime

    timestamps()
  end

  @doc false
  def changeset(segment, attrs) do
    segment
    |> cast(attrs, [:adp_id, :user_id, :segment_id, :expires_at])
    |> validate_required([:adp_id, :user_id, :segment_id])
  end
end
