defmodule Bean.Payout do
  @moduledoc """
  Outbound payment state machine.

  Payment-rail agnostic FSM for tracking outbound payments. Rail-specific
  details belong in metadata or a wrapper.

  ## States

      :pending → :in_flight → :succeeded
                            ↘ :failed → :credited
  """

  @enforce_keys [:id, :amount, :max_fee, :state, :purpose, :initiated_at]
  defstruct [
    :id,
    :amount,
    :max_fee,
    :state,
    :purpose,
    :reference_id,
    :reference_type,
    :fee,
    :failure_reason,
    :initiated_at,
    :completed_at,
    metadata: %{}
  ]

  @type state :: :pending | :in_flight | :succeeded | :failed | :credited

  @type t :: %__MODULE__{
          id: String.t(),
          amount: pos_integer(),
          max_fee: pos_integer(),
          state: state(),
          purpose: atom(),
          reference_id: String.t() | nil,
          reference_type: atom() | nil,
          fee: non_neg_integer() | nil,
          failure_reason: String.t() | nil,
          initiated_at: DateTime.t(),
          completed_at: DateTime.t() | nil,
          metadata: map()
        }

  @doc """
  Creates a new payout.

  ## Required attrs

  - `:id` — caller-provided unique ID
  - `:amount` — positive integer
  - `:purpose` — any atom
  - `:initiated_at` — initiation datetime

  ## Optional attrs

  - `:max_fee` — maximum fee (default 100)
  - `:reference_id`, `:reference_type` — tracking references
  - `:metadata` — arbitrary map
  """
  @spec new(map()) :: {:ok, t()} | {:error, atom()}
  def new(attrs) do
    with :ok <- validate_required(attrs, [:id, :amount, :purpose, :initiated_at]),
         :ok <- validate_amount(attrs[:amount]) do
      {:ok,
       %__MODULE__{
         id: attrs[:id],
         amount: attrs[:amount],
         max_fee: attrs[:max_fee] || 100,
         state: :pending,
         purpose: attrs[:purpose],
         reference_id: attrs[:reference_id],
         reference_type: attrs[:reference_type],
         initiated_at: attrs[:initiated_at],
         metadata: attrs[:metadata] || %{}
       }}
    end
  end

  @doc "Transitions to `:in_flight`. Allowed from `:pending` or `:failed` (retry)."
  @spec mark_in_flight(t()) :: {:ok, t()} | {:error, {:invalid_transition, state(), :in_flight}}
  def mark_in_flight(%__MODULE__{state: :pending} = payout) do
    {:ok, %{payout | state: :in_flight}}
  end

  def mark_in_flight(%__MODULE__{state: :failed} = payout) do
    {:ok, %{payout | state: :in_flight, failure_reason: nil}}
  end

  def mark_in_flight(%__MODULE__{state: state}) do
    {:error, {:invalid_transition, state, :in_flight}}
  end

  @doc "Transitions to `:succeeded` with fee and completion time."
  @spec mark_succeeded(t(), non_neg_integer(), DateTime.t()) ::
          {:ok, t()} | {:error, {:invalid_transition, state(), :succeeded}}
  def mark_succeeded(%__MODULE__{state: :in_flight} = payout, fee, completed_at) do
    {:ok, %{payout | state: :succeeded, fee: fee, completed_at: completed_at}}
  end

  def mark_succeeded(%__MODULE__{state: state}, _fee, _completed_at) do
    {:error, {:invalid_transition, state, :succeeded}}
  end

  @doc "Transitions to `:failed` with reason and completion time."
  @spec mark_failed(t(), String.t(), DateTime.t()) ::
          {:ok, t()} | {:error, {:invalid_transition, state(), :failed}}
  def mark_failed(%__MODULE__{state: :in_flight} = payout, reason, completed_at) do
    {:ok, %{payout | state: :failed, failure_reason: reason, completed_at: completed_at}}
  end

  def mark_failed(%__MODULE__{state: state}, _reason, _completed_at) do
    {:error, {:invalid_transition, state, :failed}}
  end

  @doc "Transitions to `:credited` (fallback-to-credits after permanent failure)."
  @spec mark_credited(t(), DateTime.t()) ::
          {:ok, t()} | {:error, {:invalid_transition, state(), :credited}}
  def mark_credited(%__MODULE__{state: :failed} = payout, completed_at) do
    {:ok, %{payout | state: :credited, completed_at: completed_at}}
  end

  def mark_credited(%__MODULE__{state: state}, _completed_at) do
    {:error, {:invalid_transition, state, :credited}}
  end

  @doc "Whether the payout can be retried (only from `:failed`)."
  @spec retriable?(t()) :: boolean()
  def retriable?(%__MODULE__{state: :failed}), do: true
  def retriable?(%__MODULE__{}), do: false

  @doc "Whether the payout is in a terminal state."
  @spec terminal?(t()) :: boolean()
  def terminal?(%__MODULE__{state: state}) when state in [:succeeded, :credited], do: true
  def terminal?(%__MODULE__{}), do: false

  @doc "Whether the payout is currently in progress."
  @spec in_progress?(t()) :: boolean()
  def in_progress?(%__MODULE__{state: :in_flight}), do: true
  def in_progress?(%__MODULE__{}), do: false

  defp validate_required(attrs, keys) do
    missing = Enum.find(keys, fn k -> is_nil(attrs[k]) end)
    if missing, do: {:error, :"#{missing}_required"}, else: :ok
  end

  defp validate_amount(amount) when is_integer(amount) and amount > 0, do: :ok
  defp validate_amount(_), do: {:error, :invalid_amount}
end
