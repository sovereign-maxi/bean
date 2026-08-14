defmodule Bean.Withdrawal do
  @moduledoc """
  User withdrawal lifecycle state machine.

  Tracks a withdrawal from request through payment attempt(s) to completion.
  Supports retry with exponential backoff and refund on permanent failure.

  ## States

      :pending → :sending → :succeeded
                           ↘ :failed
                           ↘ :refunded
  """

  # 21M BTC in sats
  @max_amount 2_100_000_000_000_000

  @enforce_keys [:id, :account_id, :amount, :state, :created_at]
  defstruct [
    :id,
    :account_id,
    :amount,
    :state,
    :created_at,
    :completed_at,
    :error,
    attempts: 0,
    max_attempts: 3,
    metadata: %{}
  ]

  @type state :: :pending | :sending | :succeeded | :failed | :refunded

  @type t :: %__MODULE__{
          id: String.t(),
          account_id: String.t(),
          amount: pos_integer(),
          state: state(),
          attempts: non_neg_integer(),
          max_attempts: pos_integer(),
          created_at: DateTime.t(),
          completed_at: DateTime.t() | nil,
          error: String.t() | nil,
          metadata: map()
        }

  @retry_delays [1_000, 3_000, 10_000]

  @doc """
  Creates a new withdrawal.

  ## Required attrs

  - `:id` — caller-provided unique ID
  - `:account_id` — user account identifier
  - `:amount` — positive integer
  - `:created_at` — creation datetime

  ## Optional attrs

  - `:max_attempts` — retry limit (default 3)
  - `:metadata` — arbitrary map
  """
  @spec new(map()) :: {:ok, t()} | {:error, atom()}
  def new(attrs) do
    with :ok <- validate_required(attrs, [:id, :account_id, :amount, :created_at]),
         :ok <- validate_amount(attrs[:amount]) do
      {:ok,
       %__MODULE__{
         id: attrs[:id],
         account_id: attrs[:account_id],
         amount: attrs[:amount],
         state: :pending,
         created_at: attrs[:created_at],
         max_attempts: attrs[:max_attempts] || 3,
         metadata: attrs[:metadata] || %{}
       }}
    end
  end

  @doc """
  Transitions to `:sending` and increments attempt counter.

  When retrying from `:failed`, rejects if `attempts >= max_attempts`.
  """
  @spec mark_sending(t()) :: {:ok, t()} | {:error, term()}
  def mark_sending(%__MODULE__{state: :pending} = w) do
    {:ok, %{w | state: :sending, attempts: w.attempts + 1}}
  end

  def mark_sending(%__MODULE__{state: :failed} = w) do
    if w.attempts >= w.max_attempts do
      {:error, :max_attempts_exceeded}
    else
      {:ok, %{w | state: :sending, attempts: w.attempts + 1}}
    end
  end

  def mark_sending(%__MODULE__{state: state}) do
    {:error, {:invalid_transition, state, :sending}}
  end

  @doc "Transitions to `:succeeded`."
  @spec mark_succeeded(t(), DateTime.t()) ::
          {:ok, t()} | {:error, {:invalid_transition, state(), :succeeded}}
  def mark_succeeded(%__MODULE__{state: :sending} = w, completed_at) do
    {:ok, %{w | state: :succeeded, completed_at: completed_at}}
  end

  def mark_succeeded(%__MODULE__{state: state}, _completed_at) do
    {:error, {:invalid_transition, state, :succeeded}}
  end

  @doc "Transitions to `:failed` with error reason."
  @spec mark_failed(t(), String.t(), DateTime.t()) ::
          {:ok, t()} | {:error, {:invalid_transition, state(), :failed}}
  def mark_failed(%__MODULE__{state: :sending} = w, reason, completed_at) do
    {:ok, %{w | state: :failed, error: reason, completed_at: completed_at}}
  end

  def mark_failed(%__MODULE__{state: state}, _reason, _completed_at) do
    {:error, {:invalid_transition, state, :failed}}
  end

  @doc "Transitions to `:refunded`."
  @spec mark_refunded(t(), DateTime.t()) ::
          {:ok, t()} | {:error, {:invalid_transition, state(), :refunded}}
  def mark_refunded(%__MODULE__{state: :failed} = w, completed_at) do
    {:ok, %{w | state: :refunded, completed_at: completed_at}}
  end

  def mark_refunded(%__MODULE__{state: state}, _completed_at) do
    {:error, {:invalid_transition, state, :refunded}}
  end

  @doc "Whether the withdrawal should be retried (failed and under max attempts)."
  @spec should_retry?(t()) :: boolean()
  def should_retry?(%__MODULE__{state: :failed, attempts: a, max_attempts: m}), do: a < m
  def should_retry?(%__MODULE__{}), do: false

  @doc "Returns retry delay in milliseconds based on current attempt count."
  @spec retry_delay(t()) :: pos_integer()
  def retry_delay(%__MODULE__{attempts: attempts}) do
    # attempts may be 0 (never attempted) — clamp to the first delay rather
    # than letting a negative index silently pick the LAST delay.
    Enum.at(@retry_delays, max(attempts - 1, 0), List.last(@retry_delays))
  end

  @doc "Whether the withdrawal is in a terminal state."
  @spec terminal?(t()) :: boolean()
  def terminal?(%__MODULE__{state: state}) when state in [:succeeded, :refunded], do: true
  def terminal?(%__MODULE__{}), do: false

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
