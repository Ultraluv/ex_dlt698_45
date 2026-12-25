defmodule ExDlt69845.Telemetry do
  @moduledoc """
  The frame codec emits `[:ex_dlt698_45, :frame, :encode]` and
  `[:ex_dlt698_45, :frame, :decode]` once per call, including errors.

  Measurements are `:count` (always 1), `:duration` (native monotonic units),
  and `:byte_size` (decode input including any preamble, encode output,
  or zero when there is no binary). Metadata includes `:version` (2017, 2026,
  or nil when unavailable), `:result` (:ok or :error) and `:reason` (an error
  atom or nil). Addresses, topic strings and payloads are omitted.

  Other events use the same prefix:

  * `[:framer, :discard]` counts skipped noise bytes, rejected frame candidates
    by error reason, and partial bytes dropped on reset.
  * `[:transport, :open | :read | :write | :close]` records transport, outcome
    and duration. Reads and writes include the byte count.
  * `[:client, :get | :get_list | :get_record | :get_record_list | :get_next | :get_md5 | :set | :set_list | :action | :action_list | :connect | :release | :link]`
    records request outcome, duration and skipped frame count.
  * `[:server, :service]` records server request handling count, duration, and outcome.
  * `[:virtual_bus, :broadcast]` (optional) records virtual bus bytes, endpoints, and recipients.
  * `[:raw_frame]` (opt-in via `set_raw_frame/1` or `set_raw_frame_owner/1`) emits wire
    capture bytes for read-only public services while automatically redacting write,
    authentication, security, and unknown frames.
  """

  alias ExDlt69845.{Codec, Frame}

  @public_apdu_tags [0x01, 0x81, 0x03, 0x83, 0x84, 0x05, 0x85, 0x08, 0x88, 0xEE]

  @doc "Emits a telemetry event under the `[:ex_dlt698_45 | suffix]` prefix."
  @spec emit([atom()], map(), map()) :: :ok
  def emit(suffix, measurements, metadata) when is_list(suffix) do
    :telemetry.execute([:ex_dlt698_45 | suffix], measurements, metadata)
  end

  @doc "Enables or disables on-demand raw frame capture at runtime (default: false)."
  @spec set_raw_frame(boolean()) :: :ok
  def set_raw_frame(enabled) when is_boolean(enabled) do
    :persistent_term.put({__MODULE__, :raw_frame}, enabled)
  end

  @doc """
  Enables on-demand raw frame capture for as long as the given local process is alive.
  Pass `nil` to clear the owner.
  """
  @spec set_raw_frame_owner(pid() | nil) :: :ok
  def set_raw_frame_owner(owner) when is_pid(owner) and node(owner) == node() do
    :persistent_term.put({__MODULE__, :raw_frame_owner}, owner)
  end

  def set_raw_frame_owner(nil) do
    :persistent_term.erase({__MODULE__, :raw_frame_owner})
    :ok
  end

  @doc "Returns true when on-demand raw frame capture is currently active."
  @spec raw_frame_enabled?() :: boolean()
  def raw_frame_enabled? do
    :persistent_term.get({__MODULE__, :raw_frame}, false) or
      case :persistent_term.get({__MODULE__, :raw_frame_owner}, nil) do
        nil -> false
        pid -> Process.alive?(pid)
      end
  end

  @doc "Normalizes user-supplied `:telemetry_context` into a safe flat map."
  @spec normalize_context(map() | keyword() | term()) :: map()
  def normalize_context(context) when is_list(context) do
    if Keyword.keyword?(context), do: normalize_context(Map.new(context)), else: %{}
  end

  def normalize_context(context) when is_map(context) do
    for {key, value} <- context,
        is_atom(key) or is_binary(key),
        is_binary(value) or is_atom(value) or is_number(value),
        into: %{} do
      {key, value}
    end
  end

  def normalize_context(_), do: %{}

  @doc false
  def raw_frame(direction, transport, bytes, context \\ %{}) when is_binary(bytes) do
    if raw_frame_enabled?() do
      emit_raw_frame(direction, transport, bytes, public_frame?(bytes), context)
    end

    :ok
  end

  @doc false
  def raw_decoded_frame(direction, transport, %Frame{} = frame, bytes, context \\ %{})
      when is_binary(bytes) do
    if raw_frame_enabled?() do
      emit_raw_frame(direction, transport, bytes, public_decoded_frame?(frame), context)
    end

    :ok
  end

  defp emit_raw_frame(direction, transport, bytes, public?, context) do
    redacted? = not public?

    metadata =
      Map.merge(context, %{
        direction: direction,
        transport: transport,
        bytes: if(redacted?, do: :redacted, else: bytes),
        redacted?: redacted?
      })

    emit([:raw_frame], %{byte_size: byte_size(bytes)}, metadata)
  end

  @doc false
  def frame(event, started, size, version, result) do
    operation([:frame, event], started, result, %{version: version}, %{byte_size: size})
  end

  @doc false
  def discard(counts, trigger) do
    emit([:framer, :discard], counts, %{trigger: trigger})
  end

  @doc false
  def operation(event, started, result, metadata, measurements \\ %{}, context \\ %{}) do
    {status, reason} =
      case result do
        :ok -> {:ok, nil}
        {:ok, _} -> {:ok, nil}
        {:error, reason} when is_atom(reason) -> {:error, reason}
        {:error, _} -> {:error, :operation_failed}
      end

    merged_metadata =
      context
      |> Map.merge(metadata)
      |> Map.merge(%{result: status, reason: reason})

    emit(
      event,
      Map.merge(measurements, %{count: 1, duration: System.monotonic_time() - started}),
      merged_metadata
    )
  end

  defp public_frame?(bytes) do
    case Codec.decode_silent(bytes) do
      {:ok, %Frame{} = frame} -> public_decoded_frame?(frame)
      _ -> false
    end
  end

  defp public_decoded_frame?(%Frame{payload: <<tag, _::binary>>})
       when tag in @public_apdu_tags,
       do: true

  defp public_decoded_frame?(_), do: false
end
