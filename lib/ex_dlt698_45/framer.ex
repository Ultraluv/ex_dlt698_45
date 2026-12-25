defmodule ExDlt69845.Framer do
  @moduledoc """
  Incremental scanner for a byte stream carrying either frame format.

  A framer keeps at most one incomplete candidate. Use `reset/1`
  after a link reset or when abandoning an incomplete frame.
  """
  alias ExDlt69845.{Codec, Telemetry}

  defstruct buffer: <<>>, max_frame_bytes: 0x4001

  @opaque t :: %__MODULE__{buffer: binary(), max_frame_bytes: pos_integer()}

  @doc "Starts an empty framer. The default wire frame limit is 16385 bytes."
  @spec new(keyword()) :: t()
  def new(opts \\ []) do
    limit = Keyword.get(opts, :max_frame_bytes, 0x4001)

    if is_integer(limit) and limit >= 12 and limit <= 0x3FFF * 1024 + 2 do
      %__MODULE__{max_frame_bytes: limit}
    else
      raise ArgumentError, "max_frame_bytes is outside the supported frame size range"
    end
  end

  @doc "Feeds bytes and returns decoded frames in order, followed by the updated framer."
  @spec feed(t(), binary()) :: {[ExDlt69845.Frame.t()], t()}
  def feed(%__MODULE__{} = framer, chunk) when is_binary(chunk) do
    {frames, remaining, discarded} =
      scan(framer.buffer <> chunk, framer.max_frame_bytes, [], %{})

    if map_size(discarded) > 0, do: Telemetry.discard(discarded, :scan)

    {Enum.reverse(frames), %{framer | buffer: :binary.copy(remaining)}}
  end

  @doc "Drops the currently buffered frame prefix."
  @spec reset(t()) :: t()
  def reset(%__MODULE__{} = framer) do
    if framer.buffer != <<>> do
      Telemetry.discard(%{partial_bytes: byte_size(framer.buffer)}, :reset)
    end

    %{framer | buffer: <<>>}
  end

  @doc """
  Handles an inter-frame or receive timeout on a non-empty partial buffer.

  Drops the stalled head byte and rescans the remainder so any complete valid
  frame trailing behind a truncated frame is rescued instead of discarded.
  """
  @spec frame_timeout(t()) :: {[ExDlt69845.Frame.t()], t()}
  def frame_timeout(%__MODULE__{buffer: <<>>} = framer), do: {[], framer}

  def frame_timeout(%__MODULE__{buffer: buffer, max_frame_bytes: limit} = framer) do
    {frames, discarded} = resync_timeout(buffer, limit, [], %{})

    discarded =
      if frames == [] do
        discarded
        |> count(:partial_timeout_bytes, byte_size(buffer))
        |> count(:partial_timeout, 1)
      else
        discarded
      end

    if map_size(discarded) > 0, do: Telemetry.discard(discarded, :frame_timeout)
    {Enum.reverse(frames), %{framer | buffer: <<>>}}
  end

  defp resync_timeout(<<_, rest::binary>>, limit, frames, discarded) do
    {next_frames, remaining, next_discarded} =
      scan(rest, limit, frames, count(discarded, :resync_dropped_bytes, 1))

    if remaining == <<>> do
      {next_frames, next_discarded}
    else
      resync_timeout(remaining, limit, next_frames, next_discarded)
    end
  end

  defp scan(<<>>, _, frames, discarded), do: {frames, <<>>, discarded}

  defp scan(<<0x68, rest::binary>> = candidate, limit, frames, discarded) do
    case Codec.candidate_size(candidate, limit) do
      {:ok, size} when byte_size(candidate) >= size ->
        {frame, next} = :erlang.split_binary(candidate, size)

        case Codec.decode(frame) do
          {:ok, decoded} -> scan(next, limit, [decoded | frames], discarded)
          {:error, reason} -> scan(rest, limit, frames, count(discarded, reason, 1))
        end

      {:ok, _} ->
        {frames, candidate, discarded}

      {:error, :incomplete_frame} ->
        {frames, candidate, discarded}

      {:error, reason} ->
        scan(rest, limit, frames, count(discarded, reason, 1))
    end
  end

  defp scan(<<0xFE, rest::binary>>, limit, frames, discarded),
    do: scan(rest, limit, frames, discarded)

  defp scan(binary, limit, frames, discarded) do
    case :binary.match(binary, [<<0x68>>, <<0xFE>>]) do
      {offset, 1} ->
        next = binary_part(binary, offset, byte_size(binary) - offset)
        scan(next, limit, frames, count(discarded, :noise_bytes, offset))

      :nomatch ->
        {frames, <<>>, count(discarded, :noise_bytes, byte_size(binary))}
    end
  end

  defp count(counts, key, amount), do: Map.update(counts, key, amount, &(&1 + amount))
end
