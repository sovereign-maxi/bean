defmodule Bean.WithdrawalTest do
  use ExUnit.Case, async: true

  alias Bean.Withdrawal

  @now ~U[2025-01-15 12:00:00Z]
  @later ~U[2025-01-15 12:05:00Z]

  defp new_withdrawal(overrides \\ %{}) do
    attrs =
      Map.merge(
        %{id: "w_1", account_id: "acc_123", amount: 25_000, created_at: @now},
        overrides
      )

    {:ok, withdrawal} = Withdrawal.new(attrs)
    withdrawal
  end

  describe "new/1" do
    test "creates pending withdrawal" do
      w = new_withdrawal()
      assert w.state == :pending
      assert w.amount == 25_000
      assert w.account_id == "acc_123"
      assert w.attempts == 0
      assert w.max_attempts == 3
    end

    test "accepts custom max_attempts" do
      w = new_withdrawal(%{max_attempts: 5})
      assert w.max_attempts == 5
    end

    test "rejects missing account_id" do
      assert {:error, :account_id_required} =
               Withdrawal.new(%{id: "x", amount: 1000, created_at: @now})
    end

    test "rejects invalid amount" do
      assert {:error, :invalid_amount} =
               Withdrawal.new(%{id: "x", account_id: "a", amount: 0, created_at: @now})
    end

    test "rejects amount exceeding maximum" do
      assert {:error, :amount_exceeds_maximum} =
               Withdrawal.new(%{
                 id: "x",
                 account_id: "a",
                 amount: 2_100_000_000_000_001,
                 created_at: @now
               })
    end
  end

  describe "mark_sending/1" do
    test "from pending increments attempts" do
      {:ok, sending} = Withdrawal.mark_sending(new_withdrawal())
      assert sending.state == :sending
      assert sending.attempts == 1
    end

    test "from failed (retry)" do
      {:ok, sending} = Withdrawal.mark_sending(new_withdrawal())
      {:ok, failed} = Withdrawal.mark_failed(sending, "timeout", @later)
      {:ok, retry} = Withdrawal.mark_sending(failed)

      assert retry.state == :sending
      assert retry.attempts == 2
    end

    test "rejects from succeeded" do
      {:ok, sending} = Withdrawal.mark_sending(new_withdrawal())
      {:ok, succeeded} = Withdrawal.mark_succeeded(sending, @later)

      assert {:error, {:invalid_transition, :succeeded, :sending}} =
               Withdrawal.mark_sending(succeeded)
    end

    test "rejects retry when max attempts exceeded" do
      w = new_withdrawal(%{max_attempts: 1})
      {:ok, sending} = Withdrawal.mark_sending(w)
      {:ok, failed} = Withdrawal.mark_failed(sending, "err", @later)

      assert {:error, :max_attempts_exceeded} = Withdrawal.mark_sending(failed)
    end
  end

  describe "mark_succeeded/2" do
    test "from sending" do
      {:ok, sending} = Withdrawal.mark_sending(new_withdrawal())
      {:ok, succeeded} = Withdrawal.mark_succeeded(sending, @later)

      assert succeeded.state == :succeeded
      assert succeeded.completed_at == @later
    end

    test "rejects from pending" do
      assert {:error, {:invalid_transition, :pending, :succeeded}} =
               Withdrawal.mark_succeeded(new_withdrawal(), @later)
    end
  end

  describe "mark_failed/3" do
    test "from sending" do
      {:ok, sending} = Withdrawal.mark_sending(new_withdrawal())
      {:ok, failed} = Withdrawal.mark_failed(sending, "no_route", @later)

      assert failed.state == :failed
      assert failed.error == "no_route"
    end
  end

  describe "mark_refunded/2" do
    test "from failed" do
      {:ok, sending} = Withdrawal.mark_sending(new_withdrawal())
      {:ok, failed} = Withdrawal.mark_failed(sending, "permanent", @later)
      {:ok, refunded} = Withdrawal.mark_refunded(failed, @later)

      assert refunded.state == :refunded
      assert refunded.completed_at == @later
    end

    test "rejects from sending" do
      {:ok, sending} = Withdrawal.mark_sending(new_withdrawal())

      assert {:error, {:invalid_transition, :sending, :refunded}} =
               Withdrawal.mark_refunded(sending, @later)
    end
  end

  describe "should_retry?/1" do
    test "true when failed and under max" do
      {:ok, sending} = Withdrawal.mark_sending(new_withdrawal())
      {:ok, failed} = Withdrawal.mark_failed(sending, "err", @later)
      assert Withdrawal.should_retry?(failed)
    end

    test "false when at max attempts" do
      w = new_withdrawal(%{max_attempts: 1})
      {:ok, sending} = Withdrawal.mark_sending(w)
      {:ok, failed} = Withdrawal.mark_failed(sending, "err", @later)
      refute Withdrawal.should_retry?(failed)
    end

    test "false when not failed" do
      refute Withdrawal.should_retry?(new_withdrawal())
    end
  end

  describe "retry_delay/1" do
    test "exponential backoff: 1s, 3s, 10s" do
      w = new_withdrawal()
      {:ok, s1} = Withdrawal.mark_sending(w)
      assert Withdrawal.retry_delay(s1) == 1_000

      {:ok, f1} = Withdrawal.mark_failed(s1, "err", @later)
      {:ok, s2} = Withdrawal.mark_sending(f1)
      assert Withdrawal.retry_delay(s2) == 3_000

      {:ok, f2} = Withdrawal.mark_failed(s2, "err", @later)
      {:ok, s3} = Withdrawal.mark_sending(f2)
      assert Withdrawal.retry_delay(s3) == 10_000
    end

    test "caps at last delay" do
      w = new_withdrawal(%{max_attempts: 10})
      {:ok, s1} = Withdrawal.mark_sending(w)
      {:ok, f1} = Withdrawal.mark_failed(s1, "e", @later)
      {:ok, s2} = Withdrawal.mark_sending(f1)
      {:ok, f2} = Withdrawal.mark_failed(s2, "e", @later)
      {:ok, s3} = Withdrawal.mark_sending(f2)
      {:ok, f3} = Withdrawal.mark_failed(s3, "e", @later)
      {:ok, s4} = Withdrawal.mark_sending(f3)

      assert Withdrawal.retry_delay(s4) == 10_000
    end

    test "zero attempts returns the first delay, not the last" do
      # Regression: attempts=0 indexed -1 into the list and picked the
      # last (10s) delay. A fresh withdrawal should quote the first.
      w = new_withdrawal()
      assert w.attempts == 0
      assert Withdrawal.retry_delay(w) == 1_000
    end
  end

  describe "terminal?/1" do
    test "succeeded is terminal" do
      {:ok, sending} = Withdrawal.mark_sending(new_withdrawal())
      {:ok, succeeded} = Withdrawal.mark_succeeded(sending, @later)
      assert Withdrawal.terminal?(succeeded)
    end

    test "refunded is terminal" do
      {:ok, sending} = Withdrawal.mark_sending(new_withdrawal())
      {:ok, failed} = Withdrawal.mark_failed(sending, "err", @later)
      {:ok, refunded} = Withdrawal.mark_refunded(failed, @later)
      assert Withdrawal.terminal?(refunded)
    end

    test "failed is not terminal" do
      {:ok, sending} = Withdrawal.mark_sending(new_withdrawal())
      {:ok, failed} = Withdrawal.mark_failed(sending, "err", @later)
      refute Withdrawal.terminal?(failed)
    end
  end
end
