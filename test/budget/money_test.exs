defmodule Mora.Budget.MoneyTest do
  use ExUnit.Case, async: true

  alias Mora.Budget.Money

  describe "to_micros/1" do
    test "converts the major unit" do
      assert Money.to_micros(1.0) == 1_000_000
      assert Money.to_micros(2) == 2_000_000
    end

    test "rounds a sub-micro amount rather than truncating it away" do
      # truncating here would make a 0.0000005 bid a free impression
      assert Money.to_micros(0.000001) == 1
      assert Money.to_micros(0.0000005) == 1
      assert Money.to_micros(0.0000004) == 0
    end

    test "an unexpected type becomes zero rather than crashing" do
      assert Money.to_micros(nil) == 0
    end
  end

  describe "to_amount/1" do
    test "round-trips" do
      assert Money.to_amount(1_000_000) == 1.0
      # a float input is treated as micros, not as a major-unit amount
      assert Money.to_amount(1_000_000.0) == 1.0
    end

    test "accepts the Decimal that sum/1 over a bigint returns" do
      # this is the one that silently read 0.0 and understated every spend
      assert Money.to_amount(Decimal.new("4000000")) == 4.0
    end

    test "an unexpected type becomes zero" do
      assert Money.to_amount(nil) == 0.0
    end
  end

  describe "to_micros_int/1" do
    test "coerces the Decimal sum/1 returns into an integer" do
      assert Money.to_micros_int(Decimal.new("4000000")) == 4_000_000
      assert Money.to_micros_int(7) == 7
    end

    test "an unexpected type becomes zero" do
      assert Money.to_micros_int(nil) == 0
    end
  end
end
