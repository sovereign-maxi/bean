defmodule Bean.Invoice do
  @moduledoc """
  Inbound payment state machine.

  Payment-rail agnostic FSM for tracking inbound payments. Rail-specific
  details (payment_hash, BOLT11, etc.) belong in metadata or a wrapper.

  ## States

      :pending → :paid
               ↘ :expired
  """

  # 21M BTC in sats
  @max_amount 2_100_000_000_000_000

  @enforce_keys [:id, :amount, :state, :purpose, :expires_at, :created_at]
  defstruct [
    :id,
    :amount,
    :state,
    :purpose,
    :reference_id,
    :expires_at,
    :created_at,
    :paid_at,
    metadata: %{}
  ]

  @type state :: :pending | :paid | :expired

  @type t :: %__MODULE__{
          id: String.t(),
          amount: pos_integer(),
          state: state(),
          purpose: atom(),
          reference_id: String.t() | nil,
          expires_at: DateTime.t(),
          created_at: DateTime.t(),
          paid_at: DateTime.t() | nil,
          metadata: map()
        }

  @doc """
  Creates a new invoice.

  ## Required attrs

  - `:id` — caller-provided unique ID
  - `:amount` — positive integer
  - `:purpose` — any atom
  - `:expires_at` — expiry datetime
  - `:created_at` — creation datetime

  ## Optional attrs

  - `:reference_id` — tracking reference
  - `:metadata` — arbitrary map
  """
  @spec new(map()) :: {:ok, t()} | {:error, atom()}
  def new(attrs) do
    with :ok <- validate_required(attrs, [:id, :amount, :purpose, :expires_at, :created_at]),
         :ok <- validate_amount(attrs[:amount]) do
      {:ok,
       %__MODULE__{
         id: attrs[:id],
         amount: attrs[:amount],
         state: :pending,
         purpose: attrs[:purpose],
         reference_id: attrs[:reference_id],
         expires_at: attrs[:expires_at],
         created_at: attrs[:created_at],
         metadata: attrs[:metadata] || %{}
       }}
    end
  end

  @doc """
  Transitions invoice to `:paid`.

  Refuses when `paid_at` is past `expires_at` — a payment landing after
  expiry must NOT auto-credit through the state machine; the consuming
  app decides how to handle late payments (refund path, manual review).
  Payment exactly at the deadline is accepted.
  """
  @spec mark_paid(t(), DateTime.t()) :: {:ok, t()} | {:error, term()}
  def mark_paid(%__MODULE__{state: :pending, expires_at: expires_at} = invoice, paid_at) do
    if DateTime.compare(paid_at, expires_at) == :gt do
      {:error, :invoice_expired}
    else
      {:ok, %{invoice | state: :paid, paid_at: paid_at}}
    end
  end

  def mark_paid(%__MODULE__{state: state}, _paid_at) do
    {:error, {:invalid_transition, state, :paid}}
  end

  @doc "Transitions invoice to `:expired`."
  @spec expire(t()) :: {:ok, t()} | {:error, {:invalid_transition, state(), :expired}}
  def expire(%__MODULE__{state: :pending} = invoice) do
    {:ok, %{invoice | state: :expired}}
  end

  def expire(%__MODULE__{state: state}) do
    {:error, {:invalid_transition, state, :expired}}
  end

  @doc """
  Whether the invoice has passed its expiry time.

  Returns `false` for terminal states (`:paid`, `:expired`).
  Only checks time for `:pending` invoices.
  """
  @spec expired?(t(), DateTime.t()) :: boolean()
  def expired?(%__MODULE__{state: state}, _now) when state in [:paid, :expired], do: false

  def expired?(%__MODULE__{expires_at: expires_at}, now) do
    DateTime.compare(now, expires_at) == :gt
  end

  @doc "Whether the invoice is in a terminal state."
  @spec terminal?(t()) :: boolean()
  def terminal?(%__MODULE__{state: state}) when state in [:paid, :expired], do: true
  def terminal?(%__MODULE__{}), do: false

  @doc "Seconds until expiry, or `:expired`."
  @spec time_until_expiry(t(), DateTime.t()) :: pos_integer() | :expired
  def time_until_expiry(%__MODULE__{expires_at: expires_at}, now) do
    diff = DateTime.diff(expires_at, now, :second)
    if diff > 0, do: diff, else: :expired
  end

  defp validate_required(attrs, keys) do
    missing = Enum.find(keys, fn k -> is_nil(attrs[k]) end)
    if missing, do: {:error, :"#{missing}_required"}, else: :ok
  end

  defp validate_amount(amount) when is_integer(amount) and amount > 0 and amount <= @max_amount,
    do: :ok

  defp validate_amount(amount) when is_integer(amount) and amount > @max_amount,
    do: {:error, :amount_exceeds_maximum}

  defp validate_amount(_), do: {:error, :invalid_amount}
end
