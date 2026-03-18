defmodule Bean.Ledger do
  @moduledoc """
  House revenue and expense ledger.

  Append-only ledger tracking platform revenue and expenses. Pure functions —
  caller provides IDs, timestamps, and manages persistence.

  ## Entry Types

  - `:revenue` — fees collected, liquidation proceeds, etc.
  - `:expense` — operator withdrawals, refunds, etc.

  Categories are caller-defined atoms — bean imposes no restrictions.
  """

  defstruct balance: 0,
            entries: [],
            revenue_by_category: %{},
            expense_by_category: %{},
            total_revenue: 0,
            total_expenses: 0,
            entry_count: 0

  @type entry_type :: :revenue | :expense

  @type entry :: %{
          id: String.t(),
          type: entry_type(),
          category: atom(),
          amount: pos_integer(),
          reference_id: String.t() | nil,
          reference_type: atom() | nil,
          metadata: map(),
          balance_after: non_neg_integer(),
          timestamp: DateTime.t()
        }

  @type t :: %__MODULE__{
          balance: non_neg_integer(),
          entries: [entry()],
          revenue_by_category: %{atom() => non_neg_integer()},
          expense_by_category: %{atom() => non_neg_integer()},
          total_revenue: non_neg_integer(),
          total_expenses: non_neg_integer(),
          entry_count: non_neg_integer()
        }

  @doc "Creates a new empty ledger."
  @spec new() :: t()
  def new, do: %__MODULE__{}

  @doc """
  Records revenue in the ledger.

  ## Options

  - `:reference_id` — optional reference to source entity
  - `:reference_type` — optional type of reference (e.g. `:trade`)
  - `:metadata` — optional map of additional data
  """
  @spec record_revenue(t(), String.t(), atom(), pos_integer(), DateTime.t(), keyword()) :: t()
  def record_revenue(%__MODULE__{} = ledger, id, category, amount, timestamp, opts \\ [])
      when is_integer(amount) and amount > 0 do
    new_balance = ledger.balance + amount

    entry = %{
      id: id,
      type: :revenue,
      category: category,
      amount: amount,
      reference_id: Keyword.get(opts, :reference_id),
      reference_type: Keyword.get(opts, :reference_type),
      metadata: Keyword.get(opts, :metadata, %{}),
      balance_after: new_balance,
      timestamp: timestamp
    }

    %{
      ledger
      | balance: new_balance,
        entries: [entry | ledger.entries],
        revenue_by_category:
          Map.update(ledger.revenue_by_category, category, amount, &(&1 + amount)),
        total_revenue: ledger.total_revenue + amount,
        entry_count: ledger.entry_count + 1
    }
  end

  @doc """
  Records an expense in the ledger. Fails if insufficient balance.

  ## Options

  - `:reference_id` — optional reference to source entity
  - `:reference_type` — optional type of reference
  - `:metadata` — optional map of additional data
  """
  @spec record_expense(t(), String.t(), atom(), pos_integer(), DateTime.t(), keyword()) ::
          {:ok, t()} | {:error, :insufficient_balance}
  def record_expense(%__MODULE__{} = ledger, id, category, amount, timestamp, opts \\ [])
      when is_integer(amount) and amount > 0 do
    if amount > ledger.balance do
      {:error, :insufficient_balance}
    else
      new_balance = ledger.balance - amount

      entry = %{
        id: id,
        type: :expense,
        category: category,
        amount: amount,
        reference_id: Keyword.get(opts, :reference_id),
        reference_type: Keyword.get(opts, :reference_type),
        metadata: Keyword.get(opts, :metadata, %{}),
        balance_after: new_balance,
        timestamp: timestamp
      }

      {:ok,
       %{
         ledger
         | balance: new_balance,
           entries: [entry | ledger.entries],
           expense_by_category:
             Map.update(ledger.expense_by_category, category, amount, &(&1 + amount)),
           total_expenses: ledger.total_expenses + amount,
           entry_count: ledger.entry_count + 1
       }}
    end
  end

  @doc "Returns the current balance."
  @spec balance(t()) :: non_neg_integer()
  def balance(%__MODULE__{balance: b}), do: b

  @doc "Returns total revenue, optionally filtered by category."
  @spec total_revenue(t()) :: non_neg_integer()
  def total_revenue(%__MODULE__{total_revenue: r}), do: r

  @spec total_revenue(t(), atom()) :: non_neg_integer()
  def total_revenue(%__MODULE__{revenue_by_category: rbc}, category) do
    Map.get(rbc, category, 0)
  end

  @doc "Returns total expenses, optionally filtered by category."
  @spec total_expenses(t()) :: non_neg_integer()
  def total_expenses(%__MODULE__{total_expenses: e}), do: e

  @spec total_expenses(t(), atom()) :: non_neg_integer()
  def total_expenses(%__MODULE__{expense_by_category: ebc}, category) do
    Map.get(ebc, category, 0)
  end

  @doc "Returns a summary stats map."
  @spec stats(t()) :: map()
  def stats(%__MODULE__{} = ledger) do
    %{
      balance: ledger.balance,
      total_revenue: ledger.total_revenue,
      total_expenses: ledger.total_expenses,
      revenue_by_category: ledger.revenue_by_category,
      expense_by_category: ledger.expense_by_category,
      entry_count: ledger.entry_count
    }
  end

  @doc "Returns paginated entry history (most recent first)."
  @spec history(t(), non_neg_integer(), non_neg_integer()) :: [entry()]
  def history(%__MODULE__{entries: entries}, limit \\ 100, offset \\ 0) do
    entries
    |> Enum.drop(offset)
    |> Enum.take(limit)
  end

  @doc """
  Rebuilds a ledger from a list of entries (oldest first).

  Useful for restoring state from a persisted log.
  """
  @spec rebuild([entry()]) :: t()
  def rebuild(entries) when is_list(entries) do
    Enum.reduce(entries, new(), fn entry, ledger ->
      case entry.type do
        :revenue ->
          %{
            ledger
            | balance: ledger.balance + entry.amount,
              entries: [entry | ledger.entries],
              revenue_by_category:
                Map.update(
                  ledger.revenue_by_category,
                  entry.category,
                  entry.amount,
                  &(&1 + entry.amount)
                ),
              total_revenue: ledger.total_revenue + entry.amount,
              entry_count: ledger.entry_count + 1
          }

        :expense ->
          %{
            ledger
            | balance: ledger.balance - entry.amount,
              entries: [entry | ledger.entries],
              expense_by_category:
                Map.update(
                  ledger.expense_by_category,
                  entry.category,
                  entry.amount,
                  &(&1 + entry.amount)
                ),
              total_expenses: ledger.total_expenses + entry.amount,
              entry_count: ledger.entry_count + 1
          }
      end
    end)
  end
end
