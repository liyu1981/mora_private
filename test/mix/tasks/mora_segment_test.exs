defmodule Mix.Tasks.Mora.SegmentTest do
  use Mora.DataCase

  import Ecto.Query

  alias Mix.Tasks.Mora.Segment
  alias Mora.Repo.AdUserSegment

  @adp "adp_segment_task"

  defp segment_ids(user_id) do
    Repo.all(
      from s in AdUserSegment,
        where: s.adp_id == ^@adp and s.user_id == ^user_id,
        select: s.segment_id,
        order_by: s.segment_id
    )
  end

  test "add is idempotent and remove deletes only the named memberships" do
    Segment.run([
      "add",
      "--adp",
      @adp,
      "--segment",
      "high_value",
      "--users",
      "u1,u2"
    ])

    # replaying the same add does not duplicate
    Segment.run([
      "add",
      "--adp",
      @adp,
      "--segment",
      "high_value",
      "--users",
      "u1,u2"
    ])

    assert segment_ids("u1") == ["high_value"]
    assert segment_ids("u2") == ["high_value"]

    Segment.run(["add", "--adp", @adp, "--segment", "other", "--users", "u1"])
    assert segment_ids("u1") == ["high_value", "other"]

    Segment.run([
      "remove",
      "--adp",
      @adp,
      "--segment",
      "high_value",
      "--users",
      "u1"
    ])

    assert segment_ids("u1") == ["other"]
    # the other user's membership of the removed segment is untouched
    assert segment_ids("u2") == ["high_value"]
  end

  test "a users-file is read one per line" do
    path =
      Path.join(
        System.tmp_dir!(),
        "mora_segment_test_#{System.unique_integer([:positive])}.txt"
      )

    File.write!(path, "u3\n\nu4\n")
    on_exit(fn -> File.rm(path) end)

    Segment.run(["add", "--adp", @adp, "--segment", "s", "--users-file", path])

    assert segment_ids("u3") == ["s"]
    assert segment_ids("u4") == ["s"]
  end
end
