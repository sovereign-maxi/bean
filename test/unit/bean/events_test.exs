defmodule Bean.EventsTest do
  use ExUnit.Case, async: true

  alias Bean.Events.{
    DailyRevenueReset,
    ExpenseRecorded,
    InvoiceCreated,
    InvoiceExpired,
    InvoicePaid,
    PayoutCredited,
    PayoutFailed,
    PayoutQueued,
    PayoutSucceeded,
    RevenueRecorded,
    SettlementCompleted,
    SettlementStarted,
    WithdrawalRefunded,
    WithdrawalRequested,
    WithdrawalSucceeded
  }

  @now ~U[2025-01-15 12:00:00Z]

  describe "RevenueRecorded" do
    test "creates with enforced keys" do
      event = %RevenueRecorded{
        entry_id: "e1",
        category: :trading_fee,
        amount: 1_000,
        balance_after: 5_000,
        timestamp: @now
      }

      assert event.entry_id == "e1"
      assert event.category == :trading_fee
      assert event.amount == 1_000
    end

    test "raises on missing keys" do
      assert_raise ArgumentError, fn ->
        struct!(RevenueRecorded, %{entry_id: "e1"})
      end
    end
  end

  describe "ExpenseRecorded" do
    test "creates with enforced keys" do
      event = %ExpenseRecorded{
        entry_id: "e2",
        category: :operator_withdrawal,
        amount: 500,
        balance_after: 4_500,
        timestamp: @now
      }

      assert event.amount == 500
    end
  end

  describe "DailyRevenueReset" do
    test "creates with category breakdown" do
      event = %DailyRevenueReset{
        date: ~D[2025-01-15],
        revenue_by_category: %{trading_fee: 10_000, liquidation_fee: 2_000},
        total: 12_000,
        timestamp: @now
      }

      assert event.total == 12_000
      assert event.revenue_by_category[:trading_fee] == 10_000
    end
  end

  describe "InvoiceCreated" do
    test "creates with all fields" do
      event = %InvoiceCreated{
        invoice_id: "inv1",
        amount: 50_000,
        purpose: :deposit,
        reference_id: "ref1",
        expires_at: DateTime.add(@now, 3600),
        timestamp: @now
      }

      assert event.purpose == :deposit
    end
  end

  describe "InvoicePaid" do
    test "creates with required fields" do
      event = %InvoicePaid{invoice_id: "inv1", amount: 50_000, purpose: :deposit, timestamp: @now}
      assert event.invoice_id == "inv1"
    end
  end

  describe "InvoiceExpired" do
    test "creates with required fields" do
      event = %InvoiceExpired{
        invoice_id: "inv1",
        amount: 50_000,
        purpose: :deposit,
        timestamp: @now
      }

      assert event.invoice_id == "inv1"
    end
  end

  describe "PayoutQueued" do
    test "creates with optional reference_id" do
      event = %PayoutQueued{
        payout_id: "p1",
        amount: 10_000,
        purpose: :profit_withdrawal,
        reference_id: "pos_123",
        timestamp: @now
      }

      assert event.reference_id == "pos_123"
    end
  end

  describe "PayoutSucceeded" do
    test "includes fee" do
      event = %PayoutSucceeded{payout_id: "p1", amount: 10_000, fee: 5, timestamp: @now}
      assert event.fee == 5
    end
  end

  describe "PayoutFailed" do
    test "includes reason" do
      event = %PayoutFailed{
        payout_id: "p1",
        amount: 10_000,
        reason: "no_route",
        timestamp: @now
      }

      assert event.reason == "no_route"
    end
  end

  describe "PayoutCredited" do
    test "includes account_id" do
      event = %PayoutCredited{
        payout_id: "p1",
        amount: 10_000,
        account_id: "acc_123",
        timestamp: @now
      }

      assert event.account_id == "acc_123"
    end
  end

  describe "WithdrawalRequested" do
    test "creates with required fields" do
      event = %WithdrawalRequested{
        withdrawal_id: "w1",
        account_id: "acc_123",
        amount: 25_000,
        timestamp: @now
      }

      assert event.amount == 25_000
    end
  end

  describe "WithdrawalSucceeded" do
    test "creates with required fields" do
      event = %WithdrawalSucceeded{
        withdrawal_id: "w1",
        account_id: "acc_123",
        amount: 25_000,
        timestamp: @now
      }

      assert event.withdrawal_id == "w1"
    end
  end

  describe "WithdrawalRefunded" do
    test "includes reason" do
      event = %WithdrawalRefunded{
        withdrawal_id: "w1",
        account_id: "acc_123",
        amount: 25_000,
        reason: "max_retries",
        timestamp: @now
      }

      assert event.reason == "max_retries"
    end
  end

  describe "SettlementStarted" do
    test "creates with date" do
      event = %SettlementStarted{date: ~D[2025-01-15], timestamp: @now}
      assert event.date == ~D[2025-01-15]
    end
  end

  describe "SettlementCompleted" do
    test "creates with full stats" do
      event = %SettlementCompleted{
        date: ~D[2025-01-15],
        positions_settled: 42,
        total_volume: 1_000_000,
        duration_ms: 2_500,
        timestamp: @now
      }

      assert event.positions_settled == 42
      assert event.duration_ms == 2_500
    end
  end
end
