defmodule MoraTest do
  use ExUnit.Case
  doctest Mora

  test "greets the world" do
    assert Mora.hello() == :world
  end
end
