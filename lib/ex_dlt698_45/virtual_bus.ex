defmodule ExDlt69845.VirtualBus do
  @moduledoc """
  In-memory virtual multi-drop serial bus for hardware-free DL/T 698.45 simulation.

  Simulates an RS-485 bus in memory without physical serial ports or OS pseudo-terminals.
  Monitors attached peers and automatically cleans up when a peer exits.
  """
  use GenServer

  alias ExDlt69845.Telemetry

  @default_name ExDlt69845.VirtualBus.Default

  @doc "Returns the default registered virtual bus name."
  @spec default_name() :: atom()
  def default_name, do: @default_name

  @doc "Starts a virtual bus GenServer."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, @default_name)
    GenServer.start_link(__MODULE__, Keyword.get(opts, :telemetry, false), name: name)
  end

  @doc "Returns the running bus PID or starts one under the given atom name."
  @spec get_or_start(pid() | atom()) :: {:ok, pid()} | {:error, term()}
  def get_or_start(bus \\ @default_name)

  def get_or_start(bus_pid) when is_pid(bus_pid), do: {:ok, bus_pid}

  def get_or_start(bus_name) when is_atom(bus_name) do
    case Process.whereis(bus_name) do
      pid when is_pid(pid) -> {:ok, pid}
      nil -> start_link(name: bus_name)
    end
  end

  @doc "Attaches a peer process to the virtual bus."
  @spec attach(pid() | atom(), pid()) :: :ok | {:error, term()}
  def attach(bus \\ @default_name, peer_pid)
      when (is_pid(bus) or is_atom(bus)) and is_pid(peer_pid) do
    with {:ok, pid} <- get_or_start(bus) do
      try do
        GenServer.call(pid, {:attach, peer_pid})
      catch
        :exit, _ -> {:error, :dead}
      end
    end
  end

  @doc "Detaches a peer process from the virtual bus."
  @spec detach(pid() | atom(), pid()) :: :ok
  def detach(bus \\ @default_name, peer_pid)
      when (is_pid(bus) or is_atom(bus)) and is_pid(peer_pid) do
    case resolve_pid(bus) do
      pid when is_pid(pid) ->
        try do
          GenServer.call(pid, {:detach, peer_pid})
        catch
          :exit, _ -> :ok
        end

      nil ->
        :ok
    end
  end

  @doc "Broadcasts raw bytes to every peer on the bus except `sender_pid`."
  @spec broadcast(pid() | atom(), pid(), binary()) :: :ok
  def broadcast(bus \\ @default_name, sender_pid, data)
      when (is_pid(bus) or is_atom(bus)) and is_pid(sender_pid) and is_binary(data) do
    case resolve_pid(bus) do
      pid when is_pid(pid) -> GenServer.cast(pid, {:broadcast, sender_pid, data})
      nil -> :ok
    end
  end

  @doc "Lists currently attached peer PIDs."
  @spec peers(pid() | atom()) :: [pid()]
  def peers(bus \\ @default_name) when is_pid(bus) or is_atom(bus) do
    case resolve_pid(bus) do
      pid when is_pid(pid) -> GenServer.call(pid, :peers)
      nil -> []
    end
  end

  @impl true
  def init(telemetry) do
    {:ok, %{peers: MapSet.new(), monitors: %{}, telemetry: telemetry}}
  end

  @impl true
  def handle_call({:attach, peer_pid}, _from, state) do
    if MapSet.member?(state.peers, peer_pid) do
      {:reply, :ok, state}
    else
      ref = Process.monitor(peer_pid)

      {:reply, :ok,
       %{
         state
         | peers: MapSet.put(state.peers, peer_pid),
           monitors: Map.put(state.monitors, peer_pid, ref)
       }}
    end
  end

  def handle_call({:detach, peer_pid}, _from, state) do
    case Map.pop(state.monitors, peer_pid) do
      {nil, _} ->
        {:reply, :ok, state}

      {ref, monitors} ->
        Process.demonitor(ref, [:flush])
        {:reply, :ok, %{state | peers: MapSet.delete(state.peers, peer_pid), monitors: monitors}}
    end
  end

  def handle_call(:peers, _from, state) do
    {:reply, MapSet.to_list(state.peers), state}
  end

  @impl true
  def handle_cast({:broadcast, sender, data}, state) do
    recipients =
      Enum.reduce(state.peers, 0, fn
        ^sender, count ->
          count

        peer, count ->
          send(peer, {:virtual_bus_data, self(), sender, data})
          count + 1
      end)

    if state.telemetry do
      Telemetry.emit(
        [:virtual_bus, :broadcast],
        %{
          count: 1,
          bytes: byte_size(data),
          recipients: recipients,
          endpoints: MapSet.size(state.peers)
        },
        %{bus_pid: self(), sender_pid: sender}
      )
    end

    {:noreply, state}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, pid, _reason}, state) do
    monitors = Map.reject(state.monitors, fn {_, r} -> r == ref end)
    {:noreply, %{state | peers: MapSet.delete(state.peers, pid), monitors: monitors}}
  end

  defp resolve_pid(bus) when is_pid(bus), do: bus
  defp resolve_pid(bus) when is_atom(bus), do: Process.whereis(bus)
end
