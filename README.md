# Bean

Stateless platform accounting library: house ledger, payment state machines, withdrawal lifecycle, and daily settlement coordination.

Source: [github.com/sovereign-maxi/bean](https://github.com/sovereign-maxi/bean)

## Installation

Add `bean` to your dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:bean, path: "../bean"}
  ]
end
```

## Overview

```
┌─────────────────────────────────────────────────────────────────┐
│                            bean                                 │
│                                                                 │
│  Inputs                                 Outputs                 │
│  ──────                                 ───────                 │
│  (id, category,      ┌──────────────┐                           │
│   amount, ts) ──────►│   Ledger     │───► balance,stats,history │
│                      └──────────────┘                           │
│                                                                 │
│  (id, amount,        ┌──────────────┐───► InvoicePaid           │
│   purpose) ─────────►│   Invoice    │───► InvoiceExpired        │
│                      └──────────────┘                           │
│                                                                 │
│  (id, amount,        ┌──────────────┐───► PayoutSucceeded       │
│   purpose) ─────────►│   Payout     │───► PayoutFailed          │
│                      └──────────────┘───► PayoutCredited        │
│                                                                 │
│  (id, account_id,    ┌──────────────┐───► WithdrawalSucceeded   │
│   amount) ──────────►│  Withdrawal  │───► WithdrawalRefunded    │
│                      └──────────────┘                           │
│                                                                 │
│  (seconds_since_     ┌──────────────┐───► :enter_preparation    │
│   midnight) ────────►│  Settlement  │───► :begin_settlement     │
│                      └──────────────┘───► :resume_trading       │
│                                                                 │
│  (Stateless - app manages GenServers/persistence/PubSub)        │
└─────────────────────────────────────────────────────────────────┘
```

## Modules

| Module | Purpose |
|--------|---------|
| `Bean.Ledger` | House revenue & expense ledger with append-only entries and balance tracking |
| `Bean.Invoice` | Inbound payment state machine (pending → paid / expired) |
| `Bean.Payout` | Outbound payment state machine (pending → in_flight → succeeded / failed → credited) |
| `Bean.Withdrawal` | User withdrawal lifecycle with retry and exponential backoff |
| `Bean.Settlement` | Daily settlement time-based state machine + checkpoint tracking |
| `Bean.Events` | Accounting domain event structs |

## Usage

### House Ledger

```elixir
alias Bean.Ledger

# Create and accumulate revenue
ledger = Ledger.new()
{:ok, ledger} = Ledger.record_revenue(ledger, "e1", :trading_fee, 1_000, DateTime.utc_now())
{:ok, ledger} = Ledger.record_revenue(ledger, "e2", :liquidation_fee, 500, DateTime.utc_now())

Ledger.balance(ledger)
# => 1_500

Ledger.total_revenue(ledger)
# => 1_500

Ledger.total_revenue(ledger, :trading_fee)
# => 1_000

# Record expense (fails if insufficient balance)
{:ok, ledger} = Ledger.record_expense(ledger, "e3", :operator_withdrawal, 200, DateTime.utc_now())

Ledger.balance(ledger)
# => 1_300

{:error, :insufficient_balance} = Ledger.record_expense(ledger, "e4", :withdrawal, 99_999, DateTime.utc_now())

# Optional metadata on entries
{:ok, ledger} = Ledger.record_revenue(ledger, "e5", :trading_fee, 100, DateTime.utc_now(),
  reference_id: "trade_42",
  reference_type: :trade,
  metadata: %{side: :long}
)

# Stats summary
Ledger.stats(ledger)
# => %{balance: 1_400, total_revenue: 1_600, total_expenses: 200,
#       revenue_by_category: %{trading_fee: 1_100, liquidation_fee: 500},
#       expense_by_category: %{operator_withdrawal: 200}, entry_count: 4}

# Paginated history (most recent first)
entries = Ledger.history(ledger, 10, 0)

# Rebuild from persisted entries (oldest first)
ledger = Ledger.rebuild(saved_entries)
```

### Invoice (Inbound Payments)

```elixir
alias Bean.Invoice

# Create a pending invoice
{:ok, inv} = Invoice.new(%{
  id: "inv_1",
  amount: 50_000,
  purpose: :deposit,
  reference_id: "user_abc",
  expires_at: DateTime.add(DateTime.utc_now(), 3600),
  created_at: DateTime.utc_now()
})
# => %Invoice{state: :pending, ...}

# Mark as paid
{:ok, paid} = Invoice.mark_paid(inv, DateTime.utc_now())
# => %Invoice{state: :paid, paid_at: ~U[...]}
# NOTE: refuses with {:error, :invoice_expired} if paid_at is past expires_at —
# late payments never auto-credit through the state machine.

# Or expire
{:ok, expired} = Invoice.expire(inv)
# => %Invoice{state: :expired}

# Invalid transitions return errors
{:error, {:invalid_transition, :paid, :expired}} = Invoice.expire(paid)

# Query helpers
Invoice.expired?(inv, DateTime.utc_now())   # => false
Invoice.terminal?(paid)                      # => true
Invoice.time_until_expiry(inv, DateTime.utc_now())  # => 3600
```

### Payout (Outbound Payments)

```elixir
alias Bean.Payout

# Create a pending payout
{:ok, payout} = Payout.new(%{
  id: "p_1",
  amount: 10_000,
  purpose: :profit_withdrawal,
  max_fee: 50,
  reference_id: "pos_123",
  reference_type: :position,
  initiated_at: DateTime.utc_now()
})

# Full lifecycle
{:ok, in_flight} = Payout.mark_in_flight(payout)
{:ok, succeeded} = Payout.mark_succeeded(in_flight, 5, DateTime.utc_now())
# => %Payout{state: :succeeded, fee: 5}

# Failure + retry
{:ok, in_flight} = Payout.mark_in_flight(payout)
{:ok, failed} = Payout.mark_failed(in_flight, "no_route", DateTime.utc_now())

Payout.retriable?(failed)   # => true
Payout.terminal?(failed)    # => false

# Retry from failed
{:ok, retried} = Payout.mark_in_flight(failed)

# Fallback to credits after permanent failure
{:ok, failed} = Payout.mark_failed(in_flight, "permanent", DateTime.utc_now())
{:ok, credited} = Payout.mark_credited(failed, DateTime.utc_now())

Payout.terminal?(credited)    # => true
Payout.in_progress?(credited) # => false
```

### Withdrawal Lifecycle

```elixir
alias Bean.Withdrawal

# Create withdrawal
{:ok, w} = Withdrawal.new(%{
  id: "w_1",
  account_id: "acc_123",
  amount: 25_000,
  created_at: DateTime.utc_now()
})

# Attempt sending
{:ok, sending} = Withdrawal.mark_sending(w)
# => %Withdrawal{state: :sending, attempts: 1}

# On failure — check retry
{:ok, failed} = Withdrawal.mark_failed(sending, "timeout", DateTime.utc_now())

Withdrawal.should_retry?(failed)  # => true (attempts: 1 < max: 3)
Withdrawal.retry_delay(failed)    # => 1_000 ms

# Retry
{:ok, sending2} = Withdrawal.mark_sending(failed)
# => %Withdrawal{state: :sending, attempts: 2}

Withdrawal.retry_delay(sending2)  # => 3_000 ms

# After max attempts, refund
{:ok, failed3} = Withdrawal.mark_failed(sending3, "no_route", DateTime.utc_now())
Withdrawal.should_retry?(failed3)  # => false (attempts: 3 >= max: 3)

{:ok, refunded} = Withdrawal.mark_refunded(failed3, DateTime.utc_now())
Withdrawal.terminal?(refunded)  # => true

# Success path
{:ok, sending} = Withdrawal.mark_sending(w)
{:ok, succeeded} = Withdrawal.mark_succeeded(sending, DateTime.utc_now())
Withdrawal.terminal?(succeeded)  # => true
```

### Daily Settlement

```elixir
alias Bean.Settlement

# Create settlement state
s = Settlement.new(next_settlement: ~U[2025-01-16 00:00:00Z])

Settlement.trading_allowed?(s)  # => true

# Time-based transitions (caller provides seconds since midnight)
seconds = Settlement.seconds_since_midnight(DateTime.utc_now())

{s, :no_change} = Settlement.transition(s, 12 * 3600)         # noon — no change
{s, :enter_preparation} = Settlement.transition(s, 23 * 3600 + 55 * 60)  # 23:55
{s, :begin_settlement} = Settlement.transition(s, 0)           # midnight

Settlement.trading_allowed?(s)  # => false (settling)

# Manual state management
s = Settlement.mark_settling(s)
s = Settlement.mark_post_settlement(s, %{positions: 42, volume: 1_000_000})
s = Settlement.mark_normal(s, ~U[2025-01-17 00:00:00Z])

# Checkpoint tracking for crash recovery
cp = Settlement.new_checkpoint("s_2025-01-16", :started, %{}, DateTime.utc_now())
cp = Settlement.advance_checkpoint(cp, :price_captured, %{prices: %{}}, DateTime.utc_now())
cp = Settlement.advance_checkpoint(cp, :trades_settled, %{count: 42}, DateTime.utc_now())

Settlement.phase_completed?(cp, :started)          # => true
Settlement.phase_completed?(cp, :lottery_executed)  # => false
Settlement.finished?(cp)                            # => false

cp = Settlement.advance_checkpoint(cp, :finished, %{}, DateTime.utc_now())
Settlement.finished?(cp)  # => true
```

## Events

| Event | Description |
|-------|-------------|
| `RevenueRecorded` | Revenue entry added to house ledger |
| `ExpenseRecorded` | Expense entry added to house ledger |
| `DailyRevenueReset` | Daily revenue stats snapshot at rollover |
| `InvoiceCreated` | Inbound payment invoice created |
| `InvoicePaid` | Invoice paid |
| `InvoiceExpired` | Invoice expired before payment |
| `PayoutQueued` | Outbound payment queued |
| `PayoutSucceeded` | Outbound payment succeeded |
| `PayoutFailed` | Outbound payment failed |
| `PayoutCredited` | Failed payout fell back to credits |
| `WithdrawalRequested` | User withdrawal initiated |
| `WithdrawalSucceeded` | Withdrawal payment succeeded |
| `WithdrawalRefunded` | Withdrawal refunded after max retries |
| `SettlementStarted` | Daily settlement process began |
| `SettlementCompleted` | Daily settlement process completed |

## Settlement Window

| Time (UTC) | State | Trading |
|------------|-------|---------|
| 00:05 – 23:55 | `:normal` | Allowed |
| 23:55 – 00:00 | `:preparation` | Blocked |
| 00:00 – 00:05 | `:settling` / `:post_settlement` | Blocked / Allowed |

## Settlement Checkpoint Phases

| Phase | Description |
|-------|-------------|
| `:started` | Settlement initiated |
| `:price_captured` | Mark prices locked |
| `:trades_settled` | All positions settled |
| `:lottery_executed` | Lottery draw completed |
| `:reset_complete` | Daily state reset |
| `:finished` | Settlement complete |

## Withdrawal Retry

| Attempt | Delay |
|---------|-------|
| 1 | 1s |
| 2 | 3s |
| 3 | 10s |
| 4+ | 10s (capped) |

Default max attempts: 3. After exhausting retries, the withdrawal transitions to `:refunded`.

## Architecture

Bean is **stateless** — apps manage their own:

- GenServers for scheduling and orchestration
- Persistence (ETS, DETS, JSONL)
- PubSub broadcasts for accounting events
- Payment rail integration (Lightning, on-chain, etc.)
- ID generation and timestamping

Example app integration:

```elixir
defmodule MyApp.AccountingServer do
  use GenServer

  alias Bean.{Ledger, Invoice, Payout, Settlement}

  def init(_opts) do
    schedule_state_check()
    {:ok, %{ledger: Ledger.new(), settlement: Settlement.new()}}
  end

  def handle_cast({:fee_collected, id, category, amount, metadata}, state) do
    ledger = Ledger.record_revenue(state.ledger, id, category, amount, DateTime.utc_now(),
      reference_id: metadata[:reference_id],
      reference_type: metadata[:reference_type]
    )
    persist_entry(hd(ledger.entries))
    broadcast(:fee_collected, hd(ledger.entries))
    {:noreply, %{state | ledger: ledger}}
  end

  def handle_info(:check_settlement, state) do
    seconds = Settlement.seconds_since_midnight(DateTime.utc_now())
    {settlement, effect} = Settlement.transition(state.settlement, seconds)

    case effect do
      :enter_preparation -> broadcast(:settlement_preparation)
      :begin_settlement -> run_settlement(settlement)
      :resume_trading -> broadcast(:trading_resumed)
      :no_change -> :ok
    end

    schedule_state_check()
    {:noreply, %{state | settlement: settlement}}
  end
end
```

## Relationship to Other Packages

Bean does not depend on or duplicate bookie, sketch, or credits:

| Package | Covers | Bean does NOT duplicate |
|---------|--------|------------------------|
| **credits** | User-side balance management (available/reserved/frozen, reservations, holds) | User balances |
| **bookie** | Order matching, position types, `Bookie.Fee` (taker fee calc) | Fee calculation |
| **sketch** | Risk engine (margin, liquidation, settlement PnL, insurance fund, ADL) | Risk/PnL math |

## Development

### Pre-commit Hook

```bash
# Enable pre-commit hooks (format, credo, tests, dialyzer)
git config core.hooksPath hooks
```

### Testing

```bash
# Run tests
mix test

# Run with coverage
mix coveralls

# Check code style
mix credo --strict
```

## Dependencies

```elixir
defp deps do
  [
    {:decimal, "~> 3.0"}
  ]
end
```

## License

MIT. See [LICENSE](LICENSE).
