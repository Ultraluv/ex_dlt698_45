defmodule ExDlt69845.Transport.Virtual do
  @moduledoc """
  `ExDlt69845.Transport` implementation backed by `ExDlt69845.VirtualBus`.

  Each opened endpoint runs a lightweight mailbox buffer process attached to the
  bus, allowing any owning or worker process to safely call `read/2`, `write/2`,
  `flush/1`, and `close/1` without mailbox ownership constraints.
  """
  @behaviour ExDlt69845.Transport
  use GenServer

  alias ExDlt69845.VirtualBus

  @impl ExDlt69845.Transport
  def open(target, _opts) do
    bus = target || VirtualBus.default_name()

    with {:ok, pid} <- GenServer.start(__MODULE__, bus) do
      Process.link(pid)
      {:ok, pid}
    end
  end

  @impl ExDlt69845.Transport
  def write(endpoint, bytes) when is_pid(endpoint) and is_binary(bytes) do
    call_endpoint(endpoint, {:write, bytes})
  end

  @impl ExDlt69845.Transport
  def read(endpoint, timeout) when is_pid(endpoint) do
    call_endpoint(endpoint, {:read, timeout}, timeout_call(timeout))
  end

  @impl ExDlt69845.Transport
  def flush(endpoint) when is_pid(endpoint) do
    call_endpoint(endpoint, :flush)
  end

  @impl ExDlt69845.Transport
  def close(endpoint) when is_pid(endpoint) do
    GenServer.stop(endpoint, :normal)
  catch
    :exit, _ -> :ok
  end

  @impl GenServer
  def init(bus) do
    with {:ok, bus_pid} <- VirtualBus.get_or_start(bus),
         :ok <- VirtualBus.attach(bus_pid, self()) do
      bus_ref = Process.monitor(bus_pid)
      {:ok, %{bus: bus_pid, bus_ref: bus_ref, queue: :queue.new(), waiter: nil, timer: nil}}
    else
      {:error, reason} -> {:stop, reason}
    end
  end

  @impl GenServer
  def handle_call({:write, _bytes}, _from, %{bus: nil} = state) do
    {:reply, {:error, :closed}, state}
  end

  def handle_call({:write, bytes}, _from, state) do
    VirtualBus.broadcast(state.bus, self(), bytes)
    {:reply, :ok, state}
  end

  def handle_call(:flush, _from, state) do
    {:reply, :ok, %{state | queue: :queue.new()}}
  end

  def handle_call({:read, timeout}, from, state) do
    case :queue.out(state.queue) do
      {{:value, data}, rest} -> {:reply, {:ok, data}, %{state | queue: rest}}
      {:empty, _} when is_nil(state.bus) -> {:reply, {:error, :closed}, state}
      {:empty, _} -> park_reader(timeout, from, state)
    end
  end

  defp park_reader(0, _from, state), do: {:reply, {:error, :timeout}, state}

  defp park_reader(timeout, from, state) do
    timer =
      if is_integer(timeout) and timeout > 0,
        do: Process.send_after(self(), :read_timeout, timeout),
        else: nil

    {:noreply, %{state | waiter: from, timer: timer}}
  end

  @impl GenServer
  def handle_info({:virtual_bus_data, bus, _sender, data}, %{bus: bus} = state)
      when is_binary(data) and byte_size(data) > 0 do
    case state.waiter do
      nil ->
        {:noreply, %{state | queue: :queue.in(data, state.queue)}}

      from ->
        cancel_timer(state.timer)
        GenServer.reply(from, {:ok, data})
        {:noreply, %{state | waiter: nil, timer: nil}}
    end
  end

  def handle_info(:read_timeout, %{waiter: from} = state) when not is_nil(from) do
    GenServer.reply(from, {:error, :timeout})
    {:noreply, %{state | waiter: nil, timer: nil}}
  end

  def handle_info({:DOWN, ref, :process, bus, _reason}, %{bus: bus, bus_ref: ref} = state) do
    cancel_timer(state.timer)
    if state.waiter, do: GenServer.reply(state.waiter, {:error, :closed})
    {:noreply, %{state | bus: nil, bus_ref: nil, waiter: nil, timer: nil}}
  end

  @impl GenServer
  def terminate(_reason, state) do
    cancel_timer(state.timer)

    if state.waiter do
      GenServer.reply(state.waiter, {:error, :closed})
    end

    if state.bus_ref, do: Process.demonitor(state.bus_ref, [:flush])
    if state.bus, do: VirtualBus.detach(state.bus, self())
    :ok
  end

  defp cancel_timer(nil), do: :ok
  defp cancel_timer(ref), do: Process.cancel_timer(ref)

  defp timeout_call(:infinity), do: :infinity
  defp timeout_call(ms) when is_integer(ms), do: ms + 1_000

  defp call_endpoint(endpoint, msg, call_timeout \\ 5_000) do
    GenServer.call(endpoint, msg, call_timeout)
  catch
    :exit, _ -> {:error, :closed}
  end
end
