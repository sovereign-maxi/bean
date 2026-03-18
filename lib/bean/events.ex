defmodule Bean.Events do
  @moduledoc """
  Accounting domain event structs.

  Plain structs with enforced keys — no behaviour, no side effects.
  The parent application decides how to publish and route these.
  """

  defmodule RevenueRecorded do
    @moduledoc "Emitted when revenue is recorded in the house ledger."
    @enforce_keys [:entry_id, :category, :amount, :balance_after, :timestamp]
    defstruct [:entry_id, :category, :amount, :balance_after, :timestamp]

    @type t :: %__MODULE__{
            entry_id: String.t(),
            category: atom(),
            amount: pos_integer(),
            balance_after: non_neg_integer(),
            timestamp: DateTime.t()
          }
  end

  defmodule ExpenseRecorded do
    @moduledoc "Emitted when an expense is recorded in the house ledger."
    @enforce_keys [:entry_id, :category, :amount, :balance_after, :timestamp]
    defstruct [:entry_id, :category, :amount, :balance_after, :timestamp]

    @type t :: %__MODULE__{
            entry_id: String.t(),
            category: atom(),
            amount: pos_integer(),
            balance_after: non_neg_integer(),
            timestamp: DateTime.t()
          }
  end

  defmodule DailyRevenueReset do
    @moduledoc "Emitted at daily reset to snapshot revenue stats."
    @enforce_keys [:date, :revenue_by_category, :total, :timestamp]
    defstruct [:date, :revenue_by_category, :total, :timestamp]

    @type t :: %__MODULE__{
            date: Date.t(),
            revenue_by_category: %{atom() => non_neg_integer()},
            total: non_neg_integer(),
            timestamp: DateTime.t()
          }
  end

  defmodule InvoiceCreated do
    @moduledoc "Emitted when an invoice is created."
    @enforce_keys [:invoice_id, :amount, :purpose, :expires_at, :timestamp]
    defstruct [:invoice_id, :amount, :purpose, :reference_id, :expires_at, :timestamp]

    @type t :: %__MODULE__{
            invoice_id: String.t(),
            amount: pos_integer(),
            purpose: atom(),
            reference_id: String.t() | nil,
            expires_at: DateTime.t(),
            timestamp: DateTime.t()
          }
  end

  defmodule InvoicePaid do
    @moduledoc "Emitted when an invoice is paid."
    @enforce_keys [:invoice_id, :amount, :purpose, :timestamp]
    defstruct [:invoice_id, :amount, :purpose, :timestamp]

    @type t :: %__MODULE__{
            invoice_id: String.t(),
            amount: pos_integer(),
            purpose: atom(),
            timestamp: DateTime.t()
          }
  end

  defmodule InvoiceExpired do
    @moduledoc "Emitted when an invoice expires."
    @enforce_keys [:invoice_id, :amount, :purpose, :timestamp]
    defstruct [:invoice_id, :amount, :purpose, :timestamp]

    @type t :: %__MODULE__{
            invoice_id: String.t(),
            amount: pos_integer(),
            purpose: atom(),
            timestamp: DateTime.t()
          }
  end

  defmodule PayoutQueued do
    @moduledoc "Emitted when a payout is queued."
    @enforce_keys [:payout_id, :amount, :purpose, :timestamp]
    defstruct [:payout_id, :amount, :purpose, :reference_id, :timestamp]

    @type t :: %__MODULE__{
            payout_id: String.t(),
            amount: pos_integer(),
            purpose: atom(),
            reference_id: String.t() | nil,
            timestamp: DateTime.t()
          }
  end

  defmodule PayoutSucceeded do
    @moduledoc "Emitted when a payout succeeds."
    @enforce_keys [:payout_id, :amount, :fee, :timestamp]
    defstruct [:payout_id, :amount, :fee, :timestamp]

    @type t :: %__MODULE__{
            payout_id: String.t(),
            amount: pos_integer(),
            fee: non_neg_integer(),
            timestamp: DateTime.t()
          }
  end

  defmodule PayoutFailed do
    @moduledoc "Emitted when a payout fails."
    @enforce_keys [:payout_id, :amount, :reason, :timestamp]
    defstruct [:payout_id, :amount, :reason, :timestamp]

    @type t :: %__MODULE__{
            payout_id: String.t(),
            amount: pos_integer(),
            reason: String.t(),
            timestamp: DateTime.t()
          }
  end

  defmodule PayoutCredited do
    @moduledoc "Emitted when a failed payout falls back to credits."
    @enforce_keys [:payout_id, :amount, :account_id, :timestamp]
    defstruct [:payout_id, :amount, :account_id, :timestamp]

    @type t :: %__MODULE__{
            payout_id: String.t(),
            amount: pos_integer(),
            account_id: String.t(),
            timestamp: DateTime.t()
          }
  end

  defmodule WithdrawalRequested do
    @moduledoc "Emitted when a withdrawal is requested."
    @enforce_keys [:withdrawal_id, :account_id, :amount, :timestamp]
    defstruct [:withdrawal_id, :account_id, :amount, :timestamp]

    @type t :: %__MODULE__{
            withdrawal_id: String.t(),
            account_id: String.t(),
            amount: pos_integer(),
            timestamp: DateTime.t()
          }
  end

  defmodule WithdrawalSucceeded do
    @moduledoc "Emitted when a withdrawal succeeds."
    @enforce_keys [:withdrawal_id, :account_id, :amount, :timestamp]
    defstruct [:withdrawal_id, :account_id, :amount, :timestamp]

    @type t :: %__MODULE__{
            withdrawal_id: String.t(),
            account_id: String.t(),
            amount: pos_integer(),
            timestamp: DateTime.t()
          }
  end

  defmodule WithdrawalRefunded do
    @moduledoc "Emitted when a withdrawal is refunded after failure."
    @enforce_keys [:withdrawal_id, :account_id, :amount, :reason, :timestamp]
    defstruct [:withdrawal_id, :account_id, :amount, :reason, :timestamp]

    @type t :: %__MODULE__{
            withdrawal_id: String.t(),
            account_id: String.t(),
            amount: pos_integer(),
            reason: String.t(),
            timestamp: DateTime.t()
          }
  end

  defmodule SettlementStarted do
    @moduledoc "Emitted when daily settlement begins."
    @enforce_keys [:date, :timestamp]
    defstruct [:date, :timestamp]

    @type t :: %__MODULE__{
            date: Date.t(),
            timestamp: DateTime.t()
          }
  end

  defmodule SettlementCompleted do
    @moduledoc "Emitted when daily settlement completes."
    @enforce_keys [:date, :positions_settled, :total_volume, :duration_ms, :timestamp]
    defstruct [:date, :positions_settled, :total_volume, :duration_ms, :timestamp]

    @type t :: %__MODULE__{
            date: Date.t(),
            positions_settled: non_neg_integer(),
            total_volume: non_neg_integer(),
            duration_ms: non_neg_integer(),
            timestamp: DateTime.t()
          }
  end
end
