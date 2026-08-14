defmodule Bean.LedgerTest do
  use ExUnit.Case, async: true

  alias Bean.Ledger

  @now ~U[2025-01-15 12:00:00Z]
  @later ~U[2025-01-15 12:05:00Z]

  describe "new/0" do
    test "creates empty ledger" do
      ledger = Ledger.new()
      assert Ledger.balance(ledger) == 0
      assert Ledger.total_revenue(ledger) == 0
      assert Ledger.total_expenses(ledger) == 0
      assert ledger.entry_count == 0
    end
  end

  describe "record_revenue/6" do
    test "increases balance" do
      {:ok, ledger} =
        Ledger.new()
        |> Ledger.record_revenue("e1", :trading_fee, 1_000, @now)

      assert Ledger.balance(ledger) == 1_000
      assert Ledger.total_revenue(ledger) == 1_000
      assert Ledger.total_revenue(ledger, :trading_fee) == 1_000
      assert ledger.entry_count == 1
    end

    test "accumulates across categories" do
      {:ok, ledger} =
        Ledger.new()
        |> Ledger.record_revenue("e1", :trading_fee, 1_000, @now)

      {:ok, ledger} = Ledger.record_revenue(ledger, "e2", :liquidation_fee, 500, @later)

      assert Ledger.balance(ledger) == 1_500
      assert Ledger.total_revenue(ledger) == 1_500
      assert Ledger.total_revenue(ledger, :trading_fee) == 1_000
      assert Ledger.total_revenue(ledger, :liquidation_fee) == 500
    end

    test "stores entry with metadata" do
      {:ok, ledger} =
        Ledger.new()
        |> Ledger.record_revenue("e1", :trading_fee, 1_000, @now,
          reference_id: "trade_1",
          reference_type: :trade,
          metadata: %{side: :long}
        )

      [entry] = Ledger.history(ledger)
      assert entry.id == "e1"
      assert entry.type == :revenue
      assert entry.category == :trading_fee
      assert entry.amount == 1_000
      assert entry.reference_id == "trade_1"
      assert entry.reference_type == :trade
      assert entry.metadata == %{side: :long}
      assert entry.balance_after == 1_000
      assert entry.timestamp == @now
    end

    test "returns unknown category as 0" do
      ledger = Ledger.new()
      assert Ledger.total_revenue(ledger, :nonexistent) == 0
    end

    test "rejects duplicate entry ID" do
      {:ok, ledger} = Ledger.record_revenue(Ledger.new(), "e1", :trading_fee, 1_000, @now)

      assert {:error, :duplicate_entry_id} =
               Ledger.record_revenue(ledger, "e1", :trading_fee, 500, @later)
    end

    test "rejects amount exceeding maximum" do
      assert {:error, :amount_exceeds_maximum} =
               Ledger.record_revenue(Ledger.new(), "e1", :trading_fee, 2_100_000_000_000_001, @now)
    end
  end

  describe "record_expense/6" do
    test "decreases balance" do
      {:ok, ledger} = Ledger.record_revenue(Ledger.new(), "e1", :trading_fee, 5_000, @now)
      {:ok, ledger} = Ledger.record_expense(ledger, "e2", :operator_withdrawal, 2_000, @later)

      assert Ledger.balance(ledger) == 3_000
      assert Ledger.total_expenses(ledger) == 2_000
      assert Ledger.total_expenses(ledger, :operator_withdrawal) == 2_000
    end

    test "rejects insufficient balance" do
      {:ok, ledger} = Ledger.record_revenue(Ledger.new(), "e1", :trading_fee, 1_000, @now)

      assert {:error, :insufficient_balance} =
               Ledger.record_expense(ledger, "e2", :operator_withdrawal, 2_000, @later)
    end

    test "allows exact balance withdrawal" do
      {:ok, ledger} = Ledger.record_revenue(Ledger.new(), "e1", :trading_fee, 1_000, @now)
      {:ok, ledger} = Ledger.record_expense(ledger, "e2", :operator_withdrawal, 1_000, @later)

      assert Ledger.balance(ledger) == 0
    end

    test "rejects duplicate entry ID" do
      {:ok, ledger} = Ledger.record_revenue(Ledger.new(), "e1", :trading_fee, 5_000, @now)

      assert {:error, :duplicate_entry_id} =
               Ledger.record_expense(ledger, "e1", :operator_withdrawal, 1_000, @later)
    end

    test "rejects amount exceeding maximum" do
      {:ok, ledger} = Ledger.record_revenue(Ledger.new(), "e1", :trading_fee, 5_000, @now)

      assert {:error, :amount_exceeds_maximum} =
               Ledger.record_expense(
                 ledger,
                 "e2",
                 :operator_withdrawal,
                 2_100_000_000_000_001,
                 @later
               )
    end
  end

  describe "stats/1" do
    test "returns summary" do
      {:ok, ledger} = Ledger.record_revenue(Ledger.new(), "e1", :trading_fee, 5_000, @now)
      {:ok, ledger} = Ledger.record_revenue(ledger, "e2", :liquidation_fee, 1_000, @now)
      {:ok, ledger} = Ledger.record_expense(ledger, "e3", :operator_withdrawal, 2_000, @later)
      stats = Ledger.stats(ledger)

      assert stats.balance == 4_000
      assert stats.total_revenue == 6_000
      assert stats.total_expenses == 2_000
      assert stats.entry_count == 3
      assert stats.revenue_by_category == %{trading_fee: 5_000, liquidation_fee: 1_000}
      assert stats.expense_by_category == %{operator_withdrawal: 2_000}
    end
  end

  describe "history/3" do
    test "returns entries most recent first" do
      {:ok, ledger} = Ledger.record_revenue(Ledger.new(), "e1", :trading_fee, 1_000, @now)
      {:ok, ledger} = Ledger.record_revenue(ledger, "e2", :trading_fee, 2_000, @later)

      entries = Ledger.history(ledger)
      assert length(entries) == 2
      assert hd(entries).id == "e2"
    end

    test "supports limit and offset" do
      {:ok, ledger} =
        Enum.reduce_while(1..5, {:ok, Ledger.new()}, fn i, {:ok, acc} ->
          case Ledger.record_revenue(acc, "e#{i}", :trading_fee, 1_000, @now) do
            {:ok, _ledger} = result -> {:cont, result}
            error -> {:halt, error}
          end
        end)

      assert length(Ledger.history(ledger, 2, 0)) == 2
      assert length(Ledger.history(ledger, 2, 3)) == 2
      assert length(Ledger.history(ledger, 10, 4)) == 1
    end
  end

  describe "rebuild/1" do
    test "reconstructs ledger from entries" do
      {:ok, original} = Ledger.record_revenue(Ledger.new(), "e1", :trading_fee, 5_000, @now)
      {:ok, original} = Ledger.record_revenue(original, "e2", :liquidation_fee, 1_000, @later)

      {:ok, original} =
        Ledger.record_expense(original, "e3", :operator_withdrawal, 2_000, @later)

      entries = original.entries |> Enum.reverse()
      {:ok, rebuilt} = Ledger.rebuild(entries)

      assert Ledger.balance(rebuilt) == Ledger.balance(original)
      assert Ledger.total_revenue(rebuilt) == Ledger.total_revenue(original)
      assert Ledger.total_expenses(rebuilt) == Ledger.total_expenses(original)
      assert rebuilt.entry_count == original.entry_count
    end

    test "rebuilds empty list" do
      {:ok, ledger} = Ledger.rebuild([])
      assert Ledger.balance(ledger) == 0
    end

    test "rejects negative balance during rebuild" do
      entries = [
        %{
          id: "e1",
          type: :expense,
          category: :withdrawal,
          amount: 1_000,
          balance_after: -1_000,
          timestamp: @now
        }
      ]

      assert {:error, :negative_balance_during_rebuild} = Ledger.rebuild(entries)
    end

    test "rejects balance_after mismatch" do
      entries = [
        %{
          id: "e1",
          type: :revenue,
          category: :trading_fee,
          amount: 1_000,
          balance_after: 9_999,
          timestamp: @now
        }
      ]

      assert {:error, :balance_after_mismatch} = Ledger.rebuild(entries)
    end

    test "rejects duplicate entry IDs" do
      entries = [
        %{
          id: "e1",
          type: :revenue,
          category: :trading_fee,
          amount: 1_000,
          balance_after: 1_000,
          timestamp: @now
        },
        %{
          id: "e1",
          type: :revenue,
          category: :trading_fee,
          amount: 500,
          balance_after: 1_500,
          timestamp: @later
        }
      ]

      assert {:error, :duplicate_entry_id} = Ledger.rebuild(entries)
    end

    test "rebuild populates the id index so post-rebuild writes stay protected" do
      entries = [
        %{
          id: "e1",
          type: :revenue,
          category: :trading_fee,
          amount: 500,
          balance_after: 500,
          timestamp: @now
        }
      ]

      {:ok, ledger} = Ledger.rebuild(entries)

      # The duplicate check must work against REBUILT history, not just
      # entries written since boot.
      assert {:error, :duplicate_entry_id} =
               Ledger.record_revenue(ledger, "e1", :trading_fee, 100, @later)
    end
  end
end
