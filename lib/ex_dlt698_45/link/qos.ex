defmodule ExDlt69845.Link.QoS do
  @moduledoc """
  DL/T 698.45—2026 link-layer QoS 1 (at-least-once) and QoS 2 (exactly-once)
  state machine aligned with §6.4.3 (Figures 19–21) and §6.1.3.5 (Table 2).

  * QoS 1: sender sends `request` (0) -> receiver delivers and replies `ack` (1).
  * QoS 2 (three-step two-phase confirmation):
    1. sender stores and sends `request` (0);
    2. receiver holds the frame without delivering and replies `ack` (1);
    3. sender discards the stored frame and sends `confirm` (2);
    4. receiver delivers the held frame upon receiving `confirm` (2).
  """
  import Bitwise
  alias ExDlt69845.Frame
  alias ExDlt69845.Frame.Management

  defstruct pending_ack: %{}, pending_qos2: %{}, held_qos2: %{}

  @opaque t :: %__MODULE__{
            pending_ack: %{optional(byte()) => Frame.t()},
            pending_qos2: %{optional(byte()) => Frame.t()},
            held_qos2: %{optional(byte()) => Frame.t()}
          }

  @doc "Creates an empty QoS 1/2 tracker."
  @spec new() :: t()
  def new, do: %__MODULE__{}

  @doc "Registers an outgoing 2026 request frame according to its QoS level."
  @spec track_outgoing(t(), Frame.t()) ::
          {:done, Frame.t(), t()}
          | {:await_ack, Frame.t(), t()}
          | {:await_qos2_ack, Frame.t(), t()}
          | {:error, :invalid_qos_frame}
  def track_outgoing(
        %__MODULE__{} = state,
        %Frame{version: 2026, management: %Management{qos: 0}} = frame
      ),
      do: {:done, frame, state}

  def track_outgoing(
        %__MODULE__{} = state,
        %Frame{version: 2026, management: %Management{qos: 1, sequence: seq}} = frame
      ) do
    {:await_ack, frame, %{state | pending_ack: Map.put(state.pending_ack, seq, frame)}}
  end

  def track_outgoing(
        %__MODULE__{} = state,
        %Frame{version: 2026, management: %Management{qos: 2, sequence: seq}} = frame
      ) do
    {:await_qos2_ack, frame, %{state | pending_qos2: Map.put(state.pending_qos2, seq, frame)}}
  end

  def track_outgoing(_, _), do: {:error, :invalid_qos_frame}

  @doc "Processes an incoming 2026 QoS frame and returns the next protocol action."
  @spec handle_incoming(t(), Frame.t()) ::
          {:deliver, Frame.t(), Frame.t() | nil, t()}
          | {:hold, Frame.t(), t()}
          | {:duplicate, Frame.t(), t()}
          | {:acked, byte(), t()}
          | {:send_confirm, Frame.t(), t()}
          | {:ignored, t()}
  def handle_incoming(
        %__MODULE__{} = state,
        %Frame{version: 2026, management: %Management{qos: 0}} = frame
      ) do
    {:deliver, frame, nil, state}
  end

  def handle_incoming(
        %__MODULE__{} = state,
        %Frame{version: 2026, control: control, management: %Management{qos: 1, sequence: seq}} =
          frame
      ) do
    case service_type(control) do
      0 ->
        {:deliver, frame, control_reply(frame, 1), state}

      1 ->
        if Map.has_key?(state.pending_ack, seq) do
          {:acked, seq, %{state | pending_ack: Map.delete(state.pending_ack, seq)}}
        else
          {:ignored, state}
        end

      _ ->
        {:ignored, state}
    end
  end

  def handle_incoming(
        %__MODULE__{} = state,
        %Frame{version: 2026, control: control, management: %Management{qos: 2, sequence: seq}} =
          frame
      ) do
    handle_qos2(service_type(control), state, frame, seq)
  end

  def handle_incoming(%__MODULE__{} = state, _), do: {:ignored, state}

  defp handle_qos2(0, state, frame, seq) do
    ack = control_reply(frame, 1)

    if Map.has_key?(state.held_qos2, seq) do
      {:duplicate, ack, state}
    else
      {:hold, ack, %{state | held_qos2: Map.put(state.held_qos2, seq, frame)}}
    end
  end

  defp handle_qos2(1, state, _frame, seq) do
    case Map.pop(state.pending_qos2, seq) do
      {nil, _} ->
        {:ignored, state}

      {orig, rest_pending} ->
        {:send_confirm, control_reply(orig, 2), %{state | pending_qos2: rest_pending}}
    end
  end

  defp handle_qos2(2, state, _frame, seq) do
    case Map.pop(state.held_qos2, seq) do
      {nil, _} -> {:ignored, state}
      {held_frame, rest_held} -> {:deliver, held_frame, nil, %{state | held_qos2: rest_held}}
    end
  end

  defp handle_qos2(_, state, _frame, _seq), do: {:ignored, state}

  defp service_type(control), do: control &&& 0x03

  defp control_reply(%Frame{control: control} = frame, svc_type) do
    %{frame | control: (control &&& 0xFC) ||| svc_type, fragment: nil, payload: <<>>}
  end
end
