defmodule Bean.SettlementTest do
  use ExUnit.Case, async: true

  alias Bean.Settlement

  describe "new/1" do
    test "creates normal state" do
      s = Settlement.new()
      assert s.settlement_state == :normal
      assert s.last_settlement == nil
    end

    test "accepts next_settlement" do
      next = ~U[2025-01-16 00:00:00Z]
      s = Settlement.new(next_settlement: next)
      assert s.next_settlement == next
    end
  end

  describe "transition/2" do
    test "normal to preparation at 23:55" do
      s = Settlement.new()
      prep_seconds = 23 * 3_600 + 55 * 60

      {new_s, effect} = Settlement.transition(s, prep_seconds)
      assert new_s.settlement_state == :preparation
      assert effect == :enter_preparation
    end

    test "no change during normal hours" do
      s = Settlement.new()
      {new_s, effect} = Settlement.transition(s, 12 * 3_600)
      assert new_s.settlement_state == :normal
      assert effect == :no_change
    end

    test "preparation to settling at midnight" do
      s = %{Settlement.new() | settlement_state: :preparation}
      {new_s, effect} = Settlement.transition(s, 0)
      assert new_s.settlement_state == :settling
      assert effect == :begin_settlement
    end

    test "post_settlement to normal at 00:05" do
      s = %{Settlement.new() | settlement_state: :post_settlement}
      resume_seconds = 5 * 60

      {new_s, effect} = Settlement.transition(s, resume_seconds)
      assert new_s.settlement_state == :normal
      assert effect == :resume_trading
    end

    test "settling stays settling before post_settlement_start" do
      s = %{Settlement.new() | settlement_state: :settling}
      {new_s, effect} = Settlement.transition(s, 60)
      assert new_s.settlement_state == :settling
      assert effect == :no_change
    end

    test "settling returns settlement_overdue when past settlement window" do
      s = %{Settlement.new() | settlement_state: :settling}
      {new_s, effect} = Settlement.transition(s, 5 * 60)
      assert new_s.settlement_state == :settling
      assert effect == :settlement_overdue
    end

    test "preparation at noon surfaces overdue, NOT begin_settlement" do
      # Crash/restart into :preparation mid-day must not start a mid-day
      # settlement.
      s = %{Settlement.new() | settlement_state: :preparation}
      {new_s, effect} = Settlement.transition(s, 12 * 3_600)
      assert new_s.settlement_state == :preparation
      assert effect == :settlement_overdue
    end

    test "preparation at 00:03 still begins (inside window)" do
      s = %{Settlement.new() | settlement_state: :preparation}
      {new_s, effect} = Settlement.transition(s, 3 * 60)
      assert new_s.settlement_state == :settling
      assert effect == :begin_settlement
    end

    test "post_settlement late in the day resumes immediately (no 9-minute park)" do
      s = %{Settlement.new() | settlement_state: :post_settlement}
      {new_s, effect} = Settlement.transition(s, 23 * 3_600 + 56 * 60)
      assert new_s.settlement_state == :normal
      assert effect == :resume_trading
    end

    test "post_settlement before 00:05 does not resume early" do
      s = %{Settlement.new() | settlement_state: :post_settlement}
      {new_s, effect} = Settlement.transition(s, 3 * 60)
      assert new_s.settlement_state == :post_settlement
      assert effect == :no_change
    end
  end

  describe "mark_settling/1" do
    test "sets state to settling from preparation" do
      s = %{Settlement.new() | settlement_state: :preparation}
      {:ok, settled} = Settlement.mark_settling(s)
      assert settled.settlement_state == :settling
    end

    test "rejects from normal state" do
      s = Settlement.new()

      assert {:error, {:invalid_transition, :normal, :settling}} =
               Settlement.mark_settling(s)
    end

    test "rejects from settling state" do
      s = %{Settlement.new() | settlement_state: :settling}

      assert {:error, {:invalid_transition, :settling, :settling}} =
               Settlement.mark_settling(s)
    end
  end

  describe "mark_post_settlement/2" do
    test "sets state and stats from settling" do
      stats = %{positions: 42}
      s = %{Settlement.new() | settlement_state: :settling}
      {:ok, post} = Settlement.mark_post_settlement(s, stats)
      assert post.settlement_state == :post_settlement
      assert post.stats == stats
    end

    test "rejects from normal state" do
      assert {:error, {:invalid_transition, :normal, :post_settlement}} =
               Settlement.mark_post_settlement(Settlement.new(), %{})
    end

    test "rejects from preparation state" do
      s = %{Settlement.new() | settlement_state: :preparation}

      assert {:error, {:invalid_transition, :preparation, :post_settlement}} =
               Settlement.mark_post_settlement(s, %{})
    end
  end

  describe "mark_normal/2" do
    test "resets to normal with next settlement from post_settlement" do
      next = ~U[2025-01-17 00:00:00Z]
      current = ~U[2025-01-16 00:00:00Z]

      s = %{Settlement.new(next_settlement: current) | settlement_state: :post_settlement}
      {:ok, normal} = Settlement.mark_normal(s, next)
      assert normal.settlement_state == :normal
      assert normal.next_settlement == next
      assert normal.last_settlement == current
    end

    test "rejects from normal state" do
      assert {:error, {:invalid_transition, :normal, :normal}} =
               Settlement.mark_normal(Settlement.new(), ~U[2025-01-17 00:00:00Z])
    end

    test "rejects from settling state" do
      s = %{Settlement.new() | settlement_state: :settling}

      assert {:error, {:invalid_transition, :settling, :normal}} =
               Settlement.mark_normal(s, ~U[2025-01-17 00:00:00Z])
    end
  end

  describe "trading_allowed?/1" do
    test "allowed in normal" do
      assert Settlement.trading_allowed?(Settlement.new())
    end

    test "allowed in post_settlement" do
      s = %{Settlement.new() | settlement_state: :post_settlement}
      assert Settlement.trading_allowed?(s)
    end

    test "not allowed in preparation" do
      s = %{Settlement.new() | settlement_state: :preparation}
      refute Settlement.trading_allowed?(s)
    end

    test "not allowed in settling" do
      s = %{Settlement.new() | settlement_state: :settling}
      refute Settlement.trading_allowed?(s)
    end
  end

  describe "seconds_since_midnight/1" do
    test "calculates correctly" do
      dt = ~U[2025-01-15 23:55:30Z]
      assert Settlement.seconds_since_midnight(dt) == 23 * 3600 + 55 * 60 + 30
    end

    test "midnight is 0" do
      dt = ~U[2025-01-15 00:00:00Z]
      assert Settlement.seconds_since_midnight(dt) == 0
    end

    test "normalises non-UTC DateTimes instead of crashing" do
      # 2025-01-15 18:55:30 at +05:00 == 13:55:30 UTC. Fixed-offset struct
      # avoids needing a tz database.
      dt = %DateTime{
        year: 2025,
        month: 1,
        day: 15,
        hour: 18,
        minute: 55,
        second: 30,
        utc_offset: 5 * 3600,
        std_offset: 0,
        zone_abbr: "+05",
        time_zone: "+05:00"
      }

      assert Settlement.seconds_since_midnight(dt) == 13 * 3600 + 55 * 60 + 30
    end
  end

  describe "checkpoint" do
    test "new_checkpoint creates with phase" do
      now = ~U[2025-01-15 00:00:00Z]
      cp = Settlement.new_checkpoint("s_1", :started, %{}, now)

      assert cp.settlement_id == "s_1"
      assert cp.phase == :started
      assert cp.timestamp == now
    end

    test "advance_checkpoint updates phase and data" do
      now = ~U[2025-01-15 00:00:00Z]
      later = ~U[2025-01-15 00:00:10Z]
      cp = Settlement.new_checkpoint("s_1", :started, %{}, now)
      cp = Settlement.advance_checkpoint(cp, :price_captured, %{prices: %{}}, later)

      assert cp.phase == :price_captured
      assert cp.data == %{prices: %{}}
      assert cp.timestamp == later
    end

    test "phase_completed? checks order" do
      now = ~U[2025-01-15 00:00:00Z]
      cp = Settlement.new_checkpoint("s_1", :trades_settled, %{}, now)

      assert Settlement.phase_completed?(cp, :started)
      assert Settlement.phase_completed?(cp, :price_captured)
      assert Settlement.phase_completed?(cp, :trades_settled)
      refute Settlement.phase_completed?(cp, :lottery_executed)
      refute Settlement.phase_completed?(cp, :finished)
    end

    test "finished? checks terminal phase" do
      now = ~U[2025-01-15 00:00:00Z]
      cp = Settlement.new_checkpoint("s_1", :finished, %{}, now)
      assert Settlement.finished?(cp)

      cp2 = Settlement.new_checkpoint("s_2", :trades_settled, %{}, now)
      refute Settlement.finished?(cp2)
    end
  end
end
