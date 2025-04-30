defmodule Mora.Recall.AudienceUserContext do
  alias Mora.Common.Expression

  defmodule ContextQuery do
    alias Mora.Repo
    alias Mora.Repo.AdUser
    import Ecto.Query

    def query_user_data(adp_id, user_id, attrs) do
      q =
        from u in AdUser,
          where: u.adp_id == ^adp_id and u.user_id == ^user_id,
          select: map(u, ^attrs)

      case Repo.one(q) do
        nil -> %{}
        result -> result
      end
    end

    def query_session_data(_adp_id, _session_id, _attrs) do
      {:ok, %{}}
    end
  end

  def user_fns() do
    %{
      "male" => {fn ctx -> Map.get(ctx, "gender") == :male end, ["gender"]},
      "female" => {fn ctx -> Map.get(ctx, "gender") == :female end, ["gender"]},
      "age_between" =>
        {fn ctx, from, to -> Map.get(ctx, "age") >= from and Map.get(ctx, "age") < to end,
         ["age"]}
    }
  end

  def gen_context(:audience_filter, adp_id, user_id, session_id, expression) do
    fn_name_to_attr = get_fn_name_to_attr()
    attrs = Expression.compile_fn_attrs(expression, fn_name_to_attr) |> MapSet.to_list()
    fn_names = Expression.compile_fn_names(expression) |> MapSet.to_list()

    {:ok, user_data} = ContextQuery.query_user_data(adp_id, user_id, attrs)
    {:ok, session_data} = ContextQuery.query_session_data(adp_id, session_id, attrs)
    user_final_data = Map.merge(user_data, session_data)

    gen_user_context(fn_names, user_final_data)
  end

  def get_fn_name_to_attr() do
    fn_name_to_attr_map =
      user_fns()
      |> Enum.reduce(%{}, fn {name, {_fn, attrs}}, acc -> Map.put(acc, name, attrs) end)

    fn name ->
      if Map.has_key?(fn_name_to_attr_map, name) do
        Map.get(fn_name_to_attr_map, name)
      else
        raise ArgumentError, "unknown function name: #{name} found in expression"
      end
    end
  end

  defp gen_user_context(fn_names, user_final_data) do
    all_user_fns = user_fns()

    Enum.reduce(fn_names, %{}, fn fn_name, acc ->
      if Map.has_key?(all_user_fns, fn_name) do
        {impl, _} = Map.get(all_user_fns, fn_name)
        impl_info = :erlang.fun_info(impl)
        impl_arity = Keyword.fetch!(impl_info, :arity)
        Map.put(acc, fn_name, bind_user_fn(impl, impl_arity, fn_name, user_final_data))
      else
        raise ArgumentError, "unknown function name: #{fn_name} found in expression"
      end
    end)
  end

  defp bind_user_fn(impl, impl_arity, fn_name, context_data) do
    case impl_arity do
      1 ->
        fn -> impl.(context_data) end

      2 ->
        fn p1 -> impl.(context_data, p1) end

      3 ->
        fn p1, p2 -> impl.(context_data, p1, p2) end

      4 ->
        fn p1, p2, p3 -> impl.(context_data, p1, p2, p3) end

      5 ->
        fn p1, p2, p3, p4 -> impl.(context_data, p1, p2, p3, p4) end

      6 ->
        fn p1, p2, p3, p4, p5 -> impl.(context_data, p1, p2, p3, p4, p5) end

      7 ->
        fn p1, p2, p3, p4, p5, p6 -> impl.(context_data, p1, p2, p3, p4, p5, p6) end

      8 ->
        fn p1, p2, p3, p4, p5, p6, p7 -> impl.(context_data, p1, p2, p3, p4, p5, p6, p7) end

      9 ->
        fn p1, p2, p3, p4, p5, p6, p7, p8 ->
          impl.(context_data, p1, p2, p3, p4, p5, p6, p7, p8)
        end

      _ ->
        raise ArgumentError,
              "function arity must be 1-9, find #{fn_name} with arity #{impl_arity}"
    end
  end
end
