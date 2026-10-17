defmodule Mora.Repo.Migrations.AddCreativeFormat do
  use Ecto.Migration

  @moduledoc """
  Give every creative an explicit format.

  The format was previously implicit: every creative was, in effect, an image. The
  column defaults to 0 (`image`) so existing rows and every fixture that does not
  name a format keep working; the format only becomes load-bearing when a create
  or update declares a different one.
  """

  def change do
    alter table(:ad_creative) do
      add :format, :integer, null: false, default: 0
    end
  end
end
