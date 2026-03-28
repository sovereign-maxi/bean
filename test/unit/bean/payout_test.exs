defmodule Bean.PayoutTest do
  use ExUnit.Case, async: true

  alias Bean.Payout

  @now ~U[2025-01-15 12:00:00Z]
  @later ~U[2025-01-15 12:05:00Z]

  defp new_payout(overrides \\ %{}) do
    attrs =
      Map.merge(
        %{id: "p_1", amount: 10_000, purpose: :profit_withdrawal, initiated_at: @now},
        overrides
      )

    {:ok, payout} = Payout.new(attrs)
    payout
  end

  describe "new/1" do
    test "creates pending payout" do
      payout = new_payout()
      assert payout.state == :pending
      assert payout.amount == 10_000
      assert payout.max_fee == 100
      assert payout.purpose == :profit_withdrawal
      assert payout.attempts == 0
      assert payout.max_attempts == 3
    end

    test "accepts custom max_fee" do
      payout = new_payout(%{max_fee: 50})
      assert payout.max_fee == 50
    end

    test "accepts custom max_attempts" do
      payout = new_payout(%{max_attempts: 5})
      assert payout.max_attempts == 5
    end

    test "accepts optional fields" do
      payout = new_payout(%{reference_id: "pos_1", reference_type: :position, metadata: %{k: :v}})
      assert payout.reference_id == "pos_1"
      assert payout.reference_type == :position
      assert payout.metadata == %{k: :v}
    end

    test "rejects missing amount" do
      assert {:error, :amount_required} =
               Payout.new(%{id: "x", purpose: :refund, initiated_at: @now})
    end

    test "rejects invalid amount" do
      assert {:error, :invalid_amount} =
               Payout.new(%{id: "x", amount: 0, purpose: :refund, initiated_at: @now})
    end

    test "rejects amount exceeding maximum" do
      assert {:error, :amount_exceeds_maximum} =
               Payout.new(%{
                 id: "x",
                 amount: 2_100_000_000_000_001,
                 purpose: :refund,
                 initiated_at: @now
               })
    end
  end

  describe "mark_in_flight/1" do
    test "from pending" do
      {:ok, in_flight} = Payout.mark_in_flight(new_payout())
      assert in_flight.state == :in_flight
      assert in_flight.attempts == 1
    end

    test "from failed (retry)" do
      {:ok, in_flight} = Payout.mark_in_flight(new_payout())
      {:ok, failed} = Payout.mark_failed(in_flight, "no_route", @later)
      {:ok, retried} = Payout.mark_in_flight(failed)

      assert retried.state == :in_flight
      assert retried.failure_reason == nil
      assert retried.completed_at == nil
      assert retried.attempts == 2
    end

    test "rejects from succeeded" do
      {:ok, in_flight} = Payout.mark_in_flight(new_payout())
      {:ok, succeeded} = Payout.mark_succeeded(in_flight, 5, @later)

      assert {:error, {:invalid_transition, :succeeded, :in_flight}} =
               Payout.mark_in_flight(succeeded)
    end

    test "rejects retry when max attempts exceeded" do
      payout = new_payout(%{max_attempts: 1})
      {:ok, in_flight} = Payout.mark_in_flight(payout)
      {:ok, failed} = Payout.mark_failed(in_flight, "err", @later)

      assert {:error, :max_attempts_exceeded} = Payout.mark_in_flight(failed)
    end
  end

  describe "mark_succeeded/3" do
    test "from in_flight" do
      {:ok, in_flight} = Payout.mark_in_flight(new_payout())
      {:ok, succeeded} = Payout.mark_succeeded(in_flight, 5, @later)

      assert succeeded.state == :succeeded
      assert succeeded.fee == 5
      assert succeeded.completed_at == @later
    end

    test "rejects from pending" do
      assert {:error, {:invalid_transition, :pending, :succeeded}} =
               Payout.mark_succeeded(new_payout(), 0, @later)
    end

    test "rejects fee exceeding max_fee" do
      {:ok, in_flight} = Payout.mark_in_flight(new_payout())

      assert {:error, :fee_exceeds_maximum} =
               Payout.mark_succeeded(in_flight, 101, @later)
    end
  end

  describe "mark_failed/3" do
    test "from in_flight" do
      {:ok, in_flight} = Payout.mark_in_flight(new_payout())
      {:ok, failed} = Payout.mark_failed(in_flight, "timeout", @later)

      assert failed.state == :failed
      assert failed.failure_reason == "timeout"
      assert failed.completed_at == @later
    end

    test "rejects from pending" do
      assert {:error, {:invalid_transition, :pending, :failed}} =
               Payout.mark_failed(new_payout(), "err", @later)
    end
  end

  describe "mark_credited/2" do
    test "from failed" do
      {:ok, in_flight} = Payout.mark_in_flight(new_payout())
      {:ok, failed} = Payout.mark_failed(in_flight, "permanent", @later)
      {:ok, credited} = Payout.mark_credited(failed, @later)

      assert credited.state == :credited
    end

    test "rejects from in_flight" do
      {:ok, in_flight} = Payout.mark_in_flight(new_payout())

      assert {:error, {:invalid_transition, :in_flight, :credited}} =
               Payout.mark_credited(in_flight, @later)
    end
  end

  describe "retriable?/1" do
    test "true for failed under max attempts" do
      {:ok, in_flight} = Payout.mark_in_flight(new_payout())
      {:ok, failed} = Payout.mark_failed(in_flight, "err", @later)
      assert Payout.retriable?(failed)
    end

    test "false for failed at max attempts" do
      payout = new_payout(%{max_attempts: 1})
      {:ok, in_flight} = Payout.mark_in_flight(payout)
      {:ok, failed} = Payout.mark_failed(in_flight, "err", @later)
      refute Payout.retriable?(failed)
    end

    test "false for other states" do
      refute Payout.retriable?(new_payout())
    end
  end

  describe "terminal?/1" do
    test "succeeded is terminal" do
      {:ok, in_flight} = Payout.mark_in_flight(new_payout())
      {:ok, succeeded} = Payout.mark_succeeded(in_flight, 0, @later)
      assert Payout.terminal?(succeeded)
    end

    test "credited is terminal" do
      {:ok, in_flight} = Payout.mark_in_flight(new_payout())
      {:ok, failed} = Payout.mark_failed(in_flight, "err", @later)
      {:ok, credited} = Payout.mark_credited(failed, @later)
      assert Payout.terminal?(credited)
    end

    test "failed is not terminal" do
      {:ok, in_flight} = Payout.mark_in_flight(new_payout())
      {:ok, failed} = Payout.mark_failed(in_flight, "err", @later)
      refute Payout.terminal?(failed)
    end

    test "pending is not terminal" do
      refute Payout.terminal?(new_payout())
    end
  end

  describe "in_progress?/1" do
    test "true for in_flight" do
      {:ok, in_flight} = Payout.mark_in_flight(new_payout())
      assert Payout.in_progress?(in_flight)
    end

    test "false for other states" do
      refute Payout.in_progress?(new_payout())
    end
  end
end
