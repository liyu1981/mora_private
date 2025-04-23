defmodule Mora.Recall.QueryBuilder do
  def build_recall_query(:keyword, expr) do
    expr_query =
      build_recall_query_by_expr(expr, fn single_expr ->
        %{"match" => %{"keywords" => single_expr}}
      end)

    expr_query = if is_list(expr_query), do: expr_query, else: [expr_query]

    %{
      "bool" => %{
        "must" => expr_query
      }
    }
  end

  def build_recall_query(:category, expr) do
    expr_query =
      build_recall_query_by_expr(expr, fn single_expr ->
        %{"term" => %{"categories" => single_expr}}
      end)

    expr_query = if is_list(expr_query), do: expr_query, else: [expr_query]

    %{
      "bool" => %{
        "must" => expr_query
      }
    }
  end

  def build_recall_query(:custom_query, query) do
    query
  end

  def build_recall_query_by_expr(%{not: single_expr}, fn_build_single_expr) do
    %{
      "bool" => %{
        "must_not" => [build_recall_query_by_expr(single_expr, fn_build_single_expr)]
      }
    }
  end

  def build_recall_query_by_expr(%{or: expr}, fn_build_single_expr) do
    expr_query = build_recall_query_by_expr(expr, fn_build_single_expr)
    expr_query = if is_list(expr_query), do: expr_query, else: [expr_query]

    %{
      "bool" => %{
        "should" => expr_query,
        "minimum_should_match" => 1
      }
    }
  end

  def build_recall_query_by_expr(%{and: expr}, fn_build_single_expr) do
    expr_query = build_recall_query_by_expr(expr, fn_build_single_expr)
    expr_query = if is_list(expr_query), do: expr_query, else: [expr_query]

    %{
      "bool" => %{
        "must" => expr_query
      }
    }
  end

  def build_recall_query_by_expr([], _fn_build_single_expr) do
    []
  end

  def build_recall_query_by_expr([single_expr | rest_expr], fn_build_single_expr) do
    [
      build_recall_query_by_expr(single_expr, fn_build_single_expr)
      | build_recall_query_by_expr(rest_expr, fn_build_single_expr)
    ]
  end

  def build_recall_query_by_expr(single_expr, fn_build_single_expr) do
    fn_build_single_expr.(single_expr)
  end
end
