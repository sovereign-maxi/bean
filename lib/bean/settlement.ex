defmodule Bean.Settlement do
  @moduledoc """
  Daily settlement state machine and checkpoint tracking.

  Time-based state machine coordinating the daily settlement window.
  Pure functions — caller provides current time and manages scheduling.

  ## Settlement Window

      23:55:00 — Enter preparation (block new positions)
      00:00:00 — Begin settlement
      00:05:00 — Resume normal trading

  ## States

      :normal → :preparation → :settling → :post_settlement → :normal
  """

  defstruct settlement_state: :normal,
            last_settlement: nil,
            next_settlement: nil,
            stats: %{}

  @type settlement_state :: :normal | :preparation | :settling | :post_settlement

  @type t :: %__MODULE__{
          settlement_state: settlement_state(),
          last_settlement: DateTime.t() | nil,
          next_settlement: DateTime.t() | nil,
          stats: map()
        }

  # 23:55:00
  @prep_time 23 * 3_600 + 55 * 60
  # 00:05:00
  @trading_resumes_time 5 * 60

  @doc """
  Creates a new settlement state.

  ## Options

  - `:next_settlement` — when the next settlement is scheduled
  """
  @spec new(keyword()) :: t()
  def new(opts \\ []) do
    %__MODULE__{next_settlement: Keyword.get(opts, :next_settlement)}
  end

  @doc """
  Checks time and returns any state transition that should occur.

  Returns `{updated_state, effect}` where effect is one of:
  - `:no_change` — no transition needed
  - `:enter_preparation` — should block new positions
  - `:begin_settlement` — should start settlement process
  - `:resume_trading` — post-settlement complete, resume normal ops
  """
  @spec transition(t(), non_neg_integer()) ::
          {t(), :no_change | :enter_preparation | :begin_settlement | :resume_trading}
  def transition(%__MODULE__{} = state, seconds_since_midnight) do
    case {state.settlement_state, seconds_since_midnight} do
      {:normal, s} when s >= @prep_time ->
        {%{state | settlement_state: :preparation}, :enter_preparation}

      {:preparation, s} when s < @prep_time ->
        {%{state | settlement_state: :settling}, :begin_settlement}

      {:post_settlement, s} when s >= @trading_resumes_time ->
        {%{state | settlement_state: :normal}, :resume_trading}

      _ ->
        {state, :no_change}
    end
  end

  @doc "Marks the settlement as actively settling."
  @spec mark_settling(t()) :: t()
  def mark_settling(%__MODULE__{} = state) do
    %{state | settlement_state: :settling}
  end

  @doc "Marks the settlement as post-settlement with stats."
  @spec mark_post_settlement(t(), map()) :: t()
  def mark_post_settlement(%__MODULE__{} = state, stats) do
    %{state | settlement_state: :post_settlement, stats: stats}
  end

  @doc "Returns to normal state with next settlement time."
  @spec mark_normal(t(), DateTime.t()) :: t()
  def mark_normal(%__MODULE__{} = state, next_settlement) do
    %{
      state
      | settlement_state: :normal,
        last_settlement: state.next_settlement,
        next_settlement: next_settlement
    }
  end

  @doc "Whether trading is allowed in the current state."
  @spec trading_allowed?(t()) :: boolean()
  def trading_allowed?(%__MODULE__{settlement_state: s}) when s in [:normal, :post_settlement],
    do: true

  def trading_allowed?(%__MODULE__{}), do: false

  @doc "Converts a DateTime to seconds since midnight."
  @spec seconds_since_midnight(DateTime.t()) :: non_neg_integer()
  def seconds_since_midnight(%DateTime{} = dt) do
    time = DateTime.to_time(dt)
    time.hour * 3_600 + time.minute * 60 + time.second
  end

  # --- Checkpoint ---

  defmodule Checkpoint do
    @moduledoc "Settlement checkpoint for crash recovery."

    @enforce_keys [:settlement_id, :phase, :timestamp]
    defstruct [
      :settlement_id,
      :phase,
      :timestamp,
      data: %{}
    ]

    @type phase ::
            :started
            | :price_captured
            | :trades_settled
            | :lottery_executed
            | :reset_complete
            | :finished

    @type t :: %__MODULE__{
            settlement_id: String.t(),
            phase: phase(),
            data: map(),
            timestamp: DateTime.t()
          }
  end

  @doc "Creates a new settlement checkpoint."
  @spec new_checkpoint(String.t(), Checkpoint.phase(), map(), DateTime.t()) :: Checkpoint.t()
  def new_checkpoint(settlement_id, phase, data, timestamp) do
    %Checkpoint{
      settlement_id: settlement_id,
      phase: phase,
      data: data,
      timestamp: timestamp
    }
  end

  @doc "Advances a checkpoint to a new phase."
  @spec advance_checkpoint(Checkpoint.t(), Checkpoint.phase(), map(), DateTime.t()) ::
          Checkpoint.t()
  def advance_checkpoint(%Checkpoint{} = cp, phase, data, timestamp) do
    %{cp | phase: phase, data: data, timestamp: timestamp}
  end

  @phases_ordered [
    :started,
    :price_captured,
    :trades_settled,
    :lottery_executed,
    :reset_complete,
    :finished
  ]

  @doc "Whether a given phase has been completed in the checkpoint."
  @spec phase_completed?(Checkpoint.t(), Checkpoint.phase()) :: boolean()
  def phase_completed?(%Checkpoint{phase: current}, target) do
    current_idx = Enum.find_index(@phases_ordered, &(&1 == current))
    target_idx = Enum.find_index(@phases_ordered, &(&1 == target))
    current_idx != nil and target_idx != nil and current_idx >= target_idx
  end

  @doc "Whether the settlement is finished."
  @spec finished?(Checkpoint.t()) :: boolean()
  def finished?(%Checkpoint{phase: :finished}), do: true
  def finished?(%Checkpoint{}), do: false
end
