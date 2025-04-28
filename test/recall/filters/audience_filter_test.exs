defmodule Mora.Recall.Filters.AudienceFilterTest do
  use ExUnit.Case, async: true

  alias Mora.Recall.Filters.AudienceFilter

  import Mock
  import ExUnit.CaptureLog

  test "normal cases" do
    with_mock(Mora.Recall.UserContext, [:passthrough],
      gen_context: fn :audience_filter, _, _, _, _ ->
        %{
          "male" => fn -> true end,
          "age" => fn _, _ -> false end
        }
      end
    ) do
      ad = %{target_spec: {:and, [{"male", []}, {"age", [18, 25]}]}}
      assert [] == AudienceFilter.filter([ad], "adp1", "uid1", "sid1")

      ad = %{target_spec: {:and, [{"male", []}]}}
      assert [ad] == AudienceFilter.filter([ad], "adp1", "uid1", "sid1")
    end
  end

  test "edge cases" do
    assert [] == AudienceFilter.filter([], "adp1", "uid1", "sid1")

    with_mock(Mora.Recall.UserContext, [:passthrough],
      gen_context: fn :audience_filter, _, _, _, _ -> %{} end
    ) do
      log =
        capture_log(fn ->
          assert [] ==
                   AudienceFilter.filter(
                     [%{target_spec: {:or, [{"fn_true", []}]}}],
                     "adp1",
                     "uid1",
                     "sid1"
                   )
        end)

      assert log =~ "Expression eval failed for ad"
    end
  end
end
