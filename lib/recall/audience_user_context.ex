defmodule Mora.Recall.AudienceUserContext do
  alias Mora.Common.Expression

  # The `ad_users` columns any targeting function may address. The generic
  # `attribute_is` / `attribute_in` predicates take one of these as their first
  # argument, so this list is both what the SQL select fetches and what write-time
  # validation accepts.
  @targetable_attrs ~w(age_min age_max gender location language device_type os browser)

  defmodule ContextQuery do
    alias Mora.Repo
    alias Mora.Repo.AdUser
    alias Mora.Repo.AdUserSegment
    import Ecto.Query

    # Returns `{:ok, attrs}` to match query_session_data/3, which gen_context/5
    # pattern-matches against.
    def query_user_data(_adp_id, _user_id, []), do: {:ok, %{}}

    def query_user_data(adp_id, user_id, attrs) do
      q =
        from u in AdUser,
          where: u.adp_id == ^adp_id and u.user_id == ^user_id,
          select: map(u, ^to_fields(attrs))

      case Repo.one(q) do
        nil -> {:ok, %{}}
        result -> {:ok, stringify_keys(result)}
      end
    end

    def query_session_data(_adp_id, _session_id, _attrs) do
      {:ok, %{}}
    end

    @doc """
    The user's live segment memberships, as a `MapSet` of segment ids.

    Segment membership is not an `ad_users` column, so it is loaded separately and
    only when an expression actually asks for it. An expired membership is ignored.
    """
    @spec query_segments(String.t(), String.t() | nil) :: MapSet.t()
    def query_segments(adp_id, user_id) when is_binary(user_id) do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      from(s in AdUserSegment,
        where:
          s.adp_id == ^adp_id and s.user_id == ^user_id and
            (is_nil(s.expires_at) or s.expires_at > ^now),
        select: s.segment_id
      )
      |> Repo.all()
      |> MapSet.new()
    end

    def query_segments(_adp_id, _user_id), do: MapSet.new()

    # The targeting functions address attributes by string ("gender", "age_min"), but
    # Ecto's `map/2` inside `select` only accepts a list of atoms. This conversion was
    # missing, so any ad with real targeting raised
    # "expected a list of fields in `map/2` inside `select`" — the unit tests mocked
    # this query and never reached it.
    #
    # The names come from `user_fns/0`, which is hardcoded in this module, so they are
    # never derived from request data.
    defp to_fields(attrs) when is_list(attrs) do
      Enum.map(attrs, fn
        attr when is_atom(attr) -> attr
        attr when is_binary(attr) -> String.to_atom(attr)
      end)
    end

    defp to_fields(nil), do: []

    # the evaluated functions read string keys, but `map/2` returns atom keys
    defp stringify_keys(result) when is_map(result) do
      Map.new(result, fn {key, value} -> {to_string(key), value} end)
    end
  end

  # The attribute lists here are compiled into a SQL `select` against `ad_users`, so
  # they must be real column names. `ad_users` stores an age *range* in `age_min` /
  # `age_max`; the previous "age" entry did not exist and made any ad targeting
  # `age_between` fail the whole request.
  #
  # `gender` is a string column, so it is compared against strings.
  #
  # Two families: the named predicates the original builder emits (`male`, `female`,
  # `age_between`) and the generic attribute predicates added for the rest of the
  # columns. The generic two declare the whole targetable row as their columns
  # because the attribute name is an argument, not a function name.
  def user_fns do
    %{
      "male" => {fn ctx -> Map.get(ctx, "gender") == "male" end, ["gender"]},
      "female" => {fn ctx -> Map.get(ctx, "gender") == "female" end, ["gender"]},
      "age_between" => {&age_between?/3, ["age_min", "age_max"]},
      "attribute_is" => {&attribute_is?/3, @targetable_attrs},
      "attribute_in" => {&attribute_in?/3, @targetable_attrs},
      "location_within" => {&location_within?/2, ["location"]},
      "in_segment" => {&in_segment?/2, []}
    }
  end

  @doc "The user attributes a targeting expression may address."
  @spec targetable_attrs() :: [String.t()]
  def targetable_attrs, do: @targetable_attrs

  # A user matches when their age range overlaps the requested range. An unknown age
  # fails the predicate rather than matching everything.
  defp age_between?(ctx, from, to) do
    case {Map.get(ctx, "age_min"), Map.get(ctx, "age_max")} do
      {nil, _} ->
        false

      {_, nil} ->
        false

      {user_min, user_max} ->
        user_max >= from and user_min < to
    end
  end

  # `attribute_is` / `attribute_in` compare as strings, so an integer `age_min`
  # matches the JSON number 30 and the string "30" alike — the encoder does not
  # promise which one a client sends.
  defp attribute_is?(ctx, attr, value) do
    case Map.get(ctx, to_string(attr)) do
      nil -> false
      current -> to_string(current) == to_string(value)
    end
  end

  defp attribute_in?(ctx, attr, values) when is_list(values) do
    case Map.get(ctx, to_string(attr)) do
      nil -> false
      current -> Enum.any?(values, &(to_string(&1) == to_string(current)))
    end
  end

  defp attribute_in?(_ctx, _attr, _values), do: false

  # A hierarchical location code: "US-CA" matches "US-CA" and "US-CA-SF" but not
  # "US-CAN" — the boundary is a segment separator, not a character prefix.
  defp location_within?(ctx, prefix) when is_binary(prefix) do
    case Map.get(ctx, "location") do
      nil -> false
      location -> location == prefix or String.starts_with?(location, prefix <> "-")
    end
  end

  defp location_within?(_ctx, _prefix), do: false

  defp in_segment?(ctx, segment) do
    ctx
    |> Map.get("segments", MapSet.new())
    |> MapSet.member?(to_string(segment))
  end

  @doc """
  Validates a parsed targeting expression.

  Every function must exist, and every generic attribute predicate must name a
  targetable attribute. Returns `:ok` or `{:error, message}`. Called at campaign
  write time so a bad target is refused at the keyboard rather than dropping the ad
  at serve time.
  """
  @spec validate(term()) :: :ok | {:error, String.t()}
  def validate(:all), do: :ok

  def validate(expr) do
    known = Map.keys(user_fns())

    case expr |> Expression.compile_fn_names() |> Enum.reject(&Map.has_key?(user_fns(), &1)) do
      [] ->
        validate_attributes(expr)

      unknown ->
        {:error, "unknown targeting function(s): #{inspect(unknown)}; known: #{inspect(known)}"}
    end
  rescue
    e in [ArgumentError, FunctionClauseError] -> {:error, Exception.message(e)}
  end

  defp validate_attributes(expr) do
    case bad_attribute(expr) do
      nil ->
        :ok

      attr ->
        {:error,
         "unknown targeting attribute #{inspect(attr)}; known: #{inspect(@targetable_attrs)}"}
    end
  end

  defp bad_attribute({:and, list}), do: Enum.find_value(list, &bad_attribute/1)
  defp bad_attribute({:or, list}), do: Enum.find_value(list, &bad_attribute/1)
  defp bad_attribute({:not, expr}), do: bad_attribute(expr)

  defp bad_attribute({name, [attr | _]}) when name in ["attribute_is", "attribute_in"] do
    if to_string(attr) in @targetable_attrs, do: nil, else: attr
  end

  defp bad_attribute(_expr), do: nil

  def gen_context(:audience_filter, adp_id, user_id, session_id, expression) do
    fn_name_to_attr = get_fn_name_to_attr()
    attrs = Expression.compile_fn_attrs(expression, fn_name_to_attr) |> MapSet.to_list()
    fn_names = Expression.compile_fn_names(expression) |> MapSet.to_list()

    {:ok, user_data} = ContextQuery.query_user_data(adp_id, user_id, attrs)
    {:ok, session_data} = ContextQuery.query_session_data(adp_id, session_id, attrs)
    user_final_data = Map.merge(user_data, session_data)

    # segment membership is not an `ad_users` column, so it is loaded separately and
    # only when the expression actually asks for it
    user_final_data =
      if "in_segment" in fn_names do
        Map.put(user_final_data, "segments", ContextQuery.query_segments(adp_id, user_id))
      else
        user_final_data
      end

    gen_user_context(fn_names, user_final_data)
  end

  def get_fn_name_to_attr do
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
