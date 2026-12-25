defmodule ExDlt69845.Transport.Serial do
  @moduledoc """
  Serial link adapter implementing `ExDlt69845.Transport` without mandatory NIFs.

  Wraps an underlying byte driver module implementing `ExDlt69845.Transport`
  (passed via `:driver`), prepending the standard four `0xFE` serial preamble
  bytes on writes and supporting optional RS-485 direction hooks (`:before_write`,
  `:after_write`) and `:inter_frame_delay_ms`.
  """
  @behaviour ExDlt69845.Transport

  @default_preamble <<0xFE, 0xFE, 0xFE, 0xFE>>

  defstruct [
    :driver,
    :handle,
    :before_write,
    :after_write,
    preamble: @default_preamble,
    inter_frame_delay_ms: 0
  ]

  @impl true
  def open(target, opts) when is_list(opts) do
    driver = Keyword.get(opts, :driver)
    preamble = Keyword.get(opts, :preamble, @default_preamble)
    delay = Keyword.get(opts, :inter_frame_delay_ms, 0)
    before_write = Keyword.get(opts, :before_write)
    after_write = Keyword.get(opts, :after_write)

    with true <- is_atom(driver) and not is_nil(driver),
         true <- is_binary(preamble),
         true <- is_integer(delay) and delay >= 0,
         true <- valid_hook?(before_write) and valid_hook?(after_write),
         driver_opts = Keyword.get(opts, :driver_options, []),
         {:ok, handle} <- driver.open(target, driver_opts) do
      {:ok,
       %__MODULE__{
         driver: driver,
         handle: handle,
         preamble: preamble,
         inter_frame_delay_ms: delay,
         before_write: before_write,
         after_write: after_write
       }}
    else
      false -> {:error, :invalid_serial_options}
      error -> error
    end
  end

  @impl true
  def write(%__MODULE__{} = serial, bytes) when is_binary(bytes) do
    wire = serial.preamble <> bytes

    with :ok <- run_hook(serial.before_write, serial.handle) do
      write_result = serial.driver.write(serial.handle, wire)
      after_result = run_hook(serial.after_write, serial.handle)
      if serial.inter_frame_delay_ms > 0, do: Process.sleep(serial.inter_frame_delay_ms)

      case {write_result, after_result} do
        {:ok, :ok} -> :ok
        {{:error, reason}, _} -> {:error, reason}
        {:ok, {:error, reason}} -> {:error, reason}
      end
    end
  end

  @impl true
  def read(%__MODULE__{} = serial, timeout), do: serial.driver.read(serial.handle, timeout)

  @impl true
  def close(%__MODULE__{} = serial), do: serial.driver.close(serial.handle)

  @impl true
  def flush(%__MODULE__{driver: driver, handle: handle}) do
    if function_exported?(driver, :flush, 1) do
      driver.flush(handle)
    else
      :ok
    end
  end

  defp valid_hook?(nil), do: true
  defp valid_hook?(fun) when is_function(fun, 1), do: true
  defp valid_hook?(_), do: false

  defp run_hook(nil, _handle), do: :ok
  defp run_hook(fun, handle), do: fun.(handle)
end
