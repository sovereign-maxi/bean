defmodule Bean do
  @moduledoc """
  Stateless platform accounting library.

  Pure functions for house ledger accounting, payment state machines,
  withdrawal lifecycle, and daily settlement coordination. No GenServers,
  no ETS, no persistence. The parent application manages all state and I/O.

  ## Modules

  | Module | Purpose |
  |--------|---------|
  | `Bean.Ledger` | House revenue & expense ledger |
  | `Bean.Invoice` | Inbound payment state machine |
  | `Bean.Payout` | Outbound payment state machine |
  | `Bean.Withdrawal` | User withdrawal lifecycle |
  | `Bean.Settlement` | Daily settlement state machine + checkpoint |
  | `Bean.Events` | Accounting domain event structs |
  """
end
