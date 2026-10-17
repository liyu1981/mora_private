defmodule Mix.Tasks.Mora.Segment do
  use Mix.Task

  @shortdoc "Adds or removes first-party audience segment memberships"

  @moduledoc """
  Manages `ad_user_segment` memberships, the store behind the `in_segment`
  targeting function.

  Membership is explicit and tenant-scoped: a segment id is opaque to Mora, so the
  caller owns the meaning and the ingestion. Event-derived segments are a follow-up;
  this task is the deliberate, auditable path.

      mix mora.segment add    --adp adp_dev --segment high_value --users u1,u2,u3
      mix mora.segment add    --adp adp_dev --segment high_value --users-file users.txt
      mix mora.segment remove --adp adp_dev --segment high_value --users u1

  `add` is idempotent: re-adding an existing membership is a no-op, so a file can be
  replayed. `remove` deletes only the named memberships.
  """

  import Ecto.Query

  alias Mora.Repo
  alias Mora.Repo.AdUserSegment

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.start")

    case args do
      [action | rest] when action in ["add", "remove"] ->
        opts = parse!(rest)
        run_action(action, opts)

      _ ->
        Mix.raise(
          "usage: mix mora.segment add|remove --adp ADP --segment SEG " <>
            "--users a,b,c | --users-file FILE"
        )
    end
  end

  defp parse!(rest) do
    {opts, _, invalid} =
      OptionParser.parse(rest,
        strict: [adp: :string, segment: :string, users: :string, users_file: :string]
      )

    if invalid != [] do
      Mix.raise("unknown option(s): #{inspect(Enum.map(invalid, &elem(&1, 0)))}")
    end

    adp = opts[:adp] || Mix.raise("--adp is required")
    segment = opts[:segment] || Mix.raise("--segment is required")
    users = users(opts)

    if users == [] do
      Mix.raise("no users given; pass --users a,b or --users-file FILE")
    end

    %{adp: adp, segment: segment, users: users}
  end

  defp users(opts) do
    from_inline =
      case opts[:users] do
        nil -> []
        value -> value |> String.split(",", trim: true) |> Enum.map(&String.trim/1)
      end

    from_file =
      case opts[:users_file] do
        nil ->
          []

        path ->
          path
          |> File.read!()
          |> String.split(~r/\r?\n/, trim: true)
          |> Enum.map(&String.trim/1)
      end

    Enum.uniq(from_inline ++ from_file)
  end

  defp run_action("add", %{adp: adp, segment: segment, users: users}) do
    rows =
      Enum.map(users, fn user_id ->
        %{
          adp_id: adp,
          user_id: user_id,
          segment_id: segment,
          inserted_at: naive_now(),
          updated_at: naive_now()
        }
      end)

    {count, _} = Repo.insert_all(AdUserSegment, rows, on_conflict: :nothing)

    IO.puts("Added #{count} new membership(s) to segment #{segment} (adp=#{adp})")
  end

  defp run_action("remove", %{adp: adp, segment: segment, users: users}) do
    {count, _} =
      from(s in AdUserSegment,
        where: s.adp_id == ^adp and s.segment_id == ^segment and s.user_id in ^users
      )
      |> Repo.delete_all()

    IO.puts("Removed #{count} membership(s) from segment #{segment} (adp=#{adp})")
  end

  defp naive_now, do: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
end
