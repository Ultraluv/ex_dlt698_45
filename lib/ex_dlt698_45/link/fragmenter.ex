defmodule ExDlt69845.Link.Fragmenter do
  @moduledoc """
  Link-layer fragmentation and bounded reassembly state machine for DL/T 698.45
  2017 and 2026 frames.

  Handles 12-bit sequence wraparound (0..4095), 2026 zero-based first fragment
  validation, duplicate fragment detection for idempotent ACKs, and bounded
  reassembly memory budgets.
  """
  import Bitwise
  alias ExDlt69845.Frame
  alias ExDlt69845.Frame.{Fragment, Management}

  @max_seq 4096
  @default_max_bytes 65_536
  @default_max_fragments 256

  defstruct [
    :base_frame,
    :last_sequence,
    chunks: [],
    total_bytes: 0,
    count: 0,
    max_assembled_bytes: @default_max_bytes,
    max_fragments: @default_max_fragments
  ]

  @opaque t :: %__MODULE__{
            base_frame: Frame.t() | nil,
            last_sequence: 0..4095 | nil,
            chunks: [binary()],
            total_bytes: non_neg_integer(),
            count: non_neg_integer(),
            max_assembled_bytes: pos_integer(),
            max_fragments: pos_integer()
          }

  @doc "Creates a new bounded reassembly state."
  @spec new(keyword()) :: t()
  def new(opts \\ []) do
    max_bytes = Keyword.get(opts, :max_assembled_bytes, @default_max_bytes)
    max_frags = Keyword.get(opts, :max_fragments, @default_max_fragments)

    if is_integer(max_bytes) and max_bytes > 0 and is_integer(max_frags) and max_frags >= 2 do
      %__MODULE__{max_assembled_bytes: max_bytes, max_fragments: max_frags}
    else
      raise ArgumentError, "invalid fragmenter limits"
    end
  end

  @doc "Clears any in-progress reassembly buffer."
  @spec reset(t()) :: t()
  def reset(%__MODULE__{} = state) do
    %{state | base_frame: nil, last_sequence: nil, chunks: [], total_bytes: 0, count: 0}
  end

  @doc """
  Splits a frame whose payload exceeds `max_chunk_bytes` into ordered fragment frames.
  Returns `{:ok, [frame]}` unchanged when the payload fits in a single frame.
  """
  @spec split(Frame.t(), pos_integer(), keyword()) :: {:ok, [Frame.t()]} | {:error, atom()}
  def split(frame, max_chunk_bytes, opts \\ [])

  def split(%Frame{version: version, payload: payload} = frame, max_chunk_bytes, opts)
      when version in [2017, 2026] and is_binary(payload) and is_integer(max_chunk_bytes) and
             max_chunk_bytes > 0 and (version == 2017 or is_struct(frame.management, Management)) do
    start_seq = Keyword.get(opts, :start_sequence, 0)

    with :ok <- validate_start_sequence(version, payload, max_chunk_bytes, start_seq) do
      if byte_size(payload) <= max_chunk_bytes do
        {:ok, [frame]}
      else
        {:ok, build_fragments(frame, payload, max_chunk_bytes, start_seq)}
      end
    end
  end

  def split(_, _, _), do: {:error, :invalid_frame}

  defp validate_start_sequence(version, payload, max_chunk_bytes, start_seq) do
    cond do
      not (is_integer(start_seq) and start_seq in 0..4095) ->
        {:error, :invalid_sequence}

      version == 2026 and start_seq != 0 and byte_size(payload) > max_chunk_bytes ->
        {:error, :invalid_sequence}

      true ->
        :ok
    end
  end

  defp build_fragments(frame, payload, max_chunk_bytes, start_seq) do
    chunks = chunk_binary(payload, max_chunk_bytes, [])
    total = length(chunks)

    chunks
    |> Enum.with_index()
    |> Enum.map(fn {chunk, idx} ->
      seq = rem(start_seq + idx, @max_seq)
      build_fragment_frame(frame, fragment_type(idx, total), seq, idx, chunk)
    end)
  end

  defp fragment_type(0, _total), do: :first
  defp fragment_type(idx, total) when idx == total - 1, do: :last
  defp fragment_type(_idx, _total), do: :middle

  @doc "Builds a link-layer ACK frame for the given fragment sequence number."
  @spec ack_frame(Frame.t(), 0..4095) :: {:ok, Frame.t()} | {:error, atom()}
  def ack_frame(%Frame{version: version} = template, sequence)
      when version in [2017, 2026] and sequence in 0..4095 and
             (version == 2017 or is_struct(template.management, Management)) do
    {:ok, build_fragment_frame(template, :ack, sequence, 0, <<>>)}
  end

  def ack_frame(_, _), do: {:error, :invalid_fragment}

  @doc """
  Feeds a decoded frame into the reassembly state machine.

  Returns:
  * `{:complete, frame, state}` — an unfragmented frame or a fully reassembled frame.
  * `{:continue, sequence, state}` — fragment accepted; caller should ACK `sequence`.
  * `{:duplicate, sequence, state}` — duplicate fragment; caller may re-ACK `sequence`.
  * `{:ack, sequence, state}` — received a link ACK frame.
  * `{:error, reason, state}` — sequence mismatch or budget exceeded.
  """
  @spec feed(t(), Frame.t()) ::
          {:complete, Frame.t(), t()}
          | {:continue, 0..4095, t()}
          | {:duplicate, 0..4095, t()}
          | {:ack, 0..4095, t()}
          | {:error, atom(), t()}
  def feed(%__MODULE__{base_frame: nil} = state, %Frame{fragment: nil} = frame),
    do: {:complete, frame, state}

  def feed(%__MODULE__{} = state, %Frame{fragment: nil}),
    do: {:error, :unexpected_unfragmented_frame, reset(state)}

  def feed(%__MODULE__{} = state, %Frame{fragment: %Fragment{type: :ack, sequence: seq}}),
    do: {:ack, seq, state}

  def feed(
        %__MODULE__{} = state,
        %Frame{version: version, fragment: %Fragment{type: :first, sequence: seq}, payload: chunk} =
          frame
      ) do
    cond do
      version == 2026 and seq != 0 ->
        {:error, :invalid_fragment, reset(state)}

      byte_size(chunk) > state.max_assembled_bytes ->
        {:error, :reassembly_limit_exceeded, reset(state)}

      true ->
        next = %{
          state
          | base_frame: clear_fragment(frame),
            last_sequence: seq,
            chunks: [chunk],
            total_bytes: byte_size(chunk),
            count: 1
        }

        {:continue, seq, next}
    end
  end

  def feed(%__MODULE__{base_frame: nil} = state, %Frame{fragment: %Fragment{}}),
    do: {:error, :unexpected_sequence, state}

  def feed(
        %__MODULE__{last_sequence: seq} = state,
        %Frame{fragment: %Fragment{type: :middle, sequence: seq}}
      ) do
    {:duplicate, seq, state}
  end

  def feed(
        %__MODULE__{last_sequence: last_seq} = state,
        %Frame{fragment: %Fragment{type: type, sequence: seq}, payload: chunk}
      )
      when type in [:middle, :last] do
    expected = rem(last_seq + 1, @max_seq)
    new_total = state.total_bytes + byte_size(chunk)
    new_count = state.count + 1

    cond do
      seq != expected ->
        {:error, :unexpected_sequence, state}

      new_total > state.max_assembled_bytes or new_count > state.max_fragments ->
        {:error, :reassembly_limit_exceeded, reset(state)}

      type == :middle ->
        next = %{
          state
          | last_sequence: seq,
            chunks: [chunk | state.chunks],
            total_bytes: new_total,
            count: new_count
        }

        {:continue, seq, next}

      type == :last ->
        payload = IO.iodata_to_binary(Enum.reverse([chunk | state.chunks]))
        assembled = %{state.base_frame | payload: payload}
        {:complete, assembled, reset(state)}
    end
  end

  defp build_fragment_frame(%Frame{version: 2017} = frame, type, seq, _idx, payload) do
    %{
      frame
      | control: frame.control ||| 0x20,
        fragment: %Fragment{type: type, sequence: seq},
        payload: payload
    }
  end

  defp build_fragment_frame(
         %Frame{version: 2026, management: %Management{} = mgmt} = frame,
         type,
         seq,
         idx,
         payload
       ) do
    %{
      frame
      | management: %{mgmt | sequence: rem(mgmt.sequence + idx, 256)},
        fragment: %Fragment{type: type, sequence: seq},
        payload: payload
    }
  end

  defp clear_fragment(%Frame{version: 2017} = frame),
    do: %{frame | control: frame.control &&& bnot(0x20), fragment: nil, payload: <<>>}

  defp clear_fragment(%Frame{version: 2026} = frame),
    do: %{frame | fragment: nil, payload: <<>>}

  defp chunk_binary(binary, size, acc) when byte_size(binary) <= size,
    do: Enum.reverse([binary | acc])

  defp chunk_binary(binary, size, acc) do
    {head, tail} = :erlang.split_binary(binary, size)
    chunk_binary(tail, size, [head | acc])
  end
end
