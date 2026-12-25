defmodule ExDlt69845.Connection do
  @moduledoc """
  A framed connection over a pluggable transport.

  Use from one owning process and thread the updated connection through
  successive receives. `receive_frame/2` preserves buffered data on timeout
  and shares one timeout budget across all reads.
  """
  alias ExDlt69845.{Codec, Frame, Framer, Telemetry}
  alias ExDlt69845.Transport.TCP

  @enforce_keys [:transport, :handle, :framer]
  defstruct [:transport, :handle, :framer, queued: [], closed?: false, telemetry_context: %{}]

  @opaque t :: %__MODULE__{
            transport: module(),
            handle: term(),
            framer: Framer.t(),
            queued: [Frame.t()],
            closed?: boolean(),
            telemetry_context: map()
          }

  @doc "Opens a transport. The default transport accepts a TCP target `{host, port}`."
  @spec open(term(), keyword()) :: {:ok, t()} | {:error, term()}
  def open(target, opts \\ []) do
    transport = Keyword.get(opts, :transport, TCP)
    context = Telemetry.normalize_context(Keyword.get(opts, :telemetry_context))
    framer = Framer.new(opts)
    started = System.monotonic_time()

    result =
      with {:ok, handle} <- transport.open(target, Keyword.get(opts, :transport_options, [])) do
        {:ok,
         %__MODULE__{
           transport: transport,
           handle: handle,
           framer: framer,
           telemetry_context: context
         }}
      end

    Telemetry.operation(
      [:transport, :open],
      started,
      result,
      %{transport: transport},
      %{},
      context
    )

    result
  end

  @doc "Encodes a frame and writes its bytes to the transport."
  @spec send_frame(t(), Frame.t()) :: :ok | {:error, term()}
  def send_frame(%__MODULE__{closed?: true}, _), do: {:error, :closed}

  def send_frame(%__MODULE__{} = connection, frame) do
    with {:ok, wire} <- Codec.encode(frame) do
      started = System.monotonic_time()
      result = connection.transport.write(connection.handle, wire)

      Telemetry.raw_decoded_frame(
        :tx,
        connection.transport,
        frame,
        wire,
        connection.telemetry_context
      )

      Telemetry.operation(
        [:transport, :write],
        started,
        result,
        %{transport: connection.transport},
        %{byte_size: byte_size(wire)},
        connection.telemetry_context
      )

      result
    end
  end

  @doc "Reads the next valid frame and returns the updated connection."
  @spec receive_frame(t(), non_neg_integer()) :: {:ok, Frame.t(), t()} | {:error, term(), t()}
  def receive_frame(connection, timeout \\ 5_000)

  def receive_frame(%__MODULE__{} = connection, timeout)
      when is_integer(timeout) and timeout >= 0 do
    receive_until(connection, System.monotonic_time(:millisecond) + timeout, true)
  end

  @doc "Flushes pending queued frames, partial framer bytes, and transport receive buffers."
  @spec flush(t()) :: {:ok, t()} | {:error, term()}
  def flush(%__MODULE__{closed?: true}), do: {:error, :closed}

  def flush(%__MODULE__{transport: transport, handle: handle} = connection) do
    result =
      if function_exported?(transport, :flush, 1) do
        transport.flush(handle)
      else
        :ok
      end

    case result do
      :ok -> {:ok, %{connection | framer: Framer.reset(connection.framer), queued: []}}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Triggers `Framer.frame_timeout/1` on a stalled partial buffer to rescue any
  complete frames trailing behind a truncated frame.
  """
  @spec recover_timeout(t()) :: {[Frame.t()], t()}
  def recover_timeout(%__MODULE__{} = connection) do
    {rescued, framer} = Framer.frame_timeout(connection.framer)
    {rescued, %{connection | framer: framer}}
  end

  @doc false
  @spec prepend_frames(t(), [Frame.t()]) :: t()
  def prepend_frames(%__MODULE__{} = connection, []), do: connection

  def prepend_frames(%__MODULE__{} = connection, frames) when is_list(frames) do
    %{connection | queued: frames ++ connection.queued}
  end

  @doc "Closes the byte transport and discards queued frames and partial bytes."
  @spec close(t()) :: t()
  def close(%__MODULE__{closed?: true} = connection), do: connection

  def close(%__MODULE__{} = connection) do
    started = System.monotonic_time()
    :ok = connection.transport.close(connection.handle)

    Telemetry.operation(
      [:transport, :close],
      started,
      :ok,
      %{transport: connection.transport},
      %{},
      connection.telemetry_context
    )

    %{connection | closed?: true, framer: Framer.reset(connection.framer), queued: []}
  end

  defp receive_until(%{closed?: true} = connection, _, _), do: {:error, :closed, connection}

  defp receive_until(%{queued: [frame | queued]} = connection, _, _),
    do: {:ok, frame, %{connection | queued: queued}}

  defp receive_until(connection, deadline, first_read?) do
    remaining = deadline - System.monotonic_time(:millisecond)

    if first_read? or remaining > 0 do
      read_chunk(connection, deadline, max(0, remaining))
    else
      {:error, :timeout, connection}
    end
  end

  defp read_chunk(connection, deadline, timeout) do
    started = System.monotonic_time()
    result = connection.transport.read(connection.handle, timeout)

    size =
      case result do
        {:ok, chunk} -> byte_size(chunk)
        {:error, _} -> 0
      end

    Telemetry.operation(
      [:transport, :read],
      started,
      result,
      %{transport: connection.transport},
      %{byte_size: size},
      connection.telemetry_context
    )

    case result do
      {:ok, chunk} ->
        {frames, framer} = Framer.feed(connection.framer, chunk)

        emit_rx_raw_frames(frames, connection)
        receive_until(%{connection | framer: framer, queued: frames}, deadline, false)

      {:error, :timeout} ->
        {:error, :timeout, connection}

      {:error, reason} ->
        {:error, reason, close(connection)}
    end
  end

  defp emit_rx_raw_frames(frames, connection) do
    if Telemetry.raw_frame_enabled?() do
      Enum.each(frames, &emit_single_rx_raw(&1, connection))
    end
  end

  defp emit_single_rx_raw(frame, connection) do
    {:ok, wire} = Codec.encode_silent(frame)

    Telemetry.raw_decoded_frame(
      :rx,
      connection.transport,
      frame,
      wire,
      connection.telemetry_context
    )
  end
end
