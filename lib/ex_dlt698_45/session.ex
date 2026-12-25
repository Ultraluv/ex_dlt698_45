defmodule ExDlt69845.Session do
  @moduledoc """
  OTP `GenServer` wrapper around `ExDlt69845.Client` supporting both passive
  (synchronous) and active (non-blocking worker with true half-duplex `:busy`
  protection) modes, optional periodic LINK heartbeats, explicit `reconnect/2`
  or supervisor-friendly `:stop_on_close`, unsolicited REPORT handling, and
  2026 QoS 1/2, Compact, JSON, and F3 Publish/Subscribe operations.

  In passive mode (`active: false`, the default), request functions return
  `{:ok, result} | {:error, reason}`. In active mode (`active: true`), they
  immediately return `:ok` (or `{:error, :busy}` while another request is in
  flight) and send `{:ex_dlt698_45, %{op: atom()}, {:ok, result} | {:error, reason}}`
  to the calling process.
  """
  use GenServer

  alias ExDlt69845.APDU
  alias ExDlt69845.APDU.{Action, Compact, Connect, Get, Link, Proxy, Report}
  alias ExDlt69845.{Client, Connection, Frame, ObjectId}
  alias ExDlt69845.Frame.{Address, Management}

  @type request_result(ok) :: {:ok, ok} | :ok | {:error, term()}

  @doc """
  Starts a supervised session process.

  Options:
  * `:target` (required) — transport target, e.g. `{"127.0.0.1", 6980}`
  * `:address` (required) — `%ExDlt69845.Frame.Address{}`
  * `:client_options` — keyword list forwarded to `Client.open/3`
  * `:active` — when `true`, requests run in a monitored worker and immediately
    return `:ok` (or `{:error, :busy}` while another request is in flight), pushing
    `{:ex_dlt698_45, %{op: atom()}, result}` to the calling process (default `false`)
  * `:stop_on_close` — when `true`, stops the session with reason `:closed` if a
    request, report poll, or heartbeat observes `{:error, :closed}`, allowing a
    supervising `Supervisor` to restart it (default `false`)
  * `:heartbeat_interval_ms` — optional periodic LINK heartbeat interval
  * `:heartbeat_period_s` — heartbeat period field sent in LINK-Request (default `60`)
  * `:on_report` — optional callback `fn notification, metadata -> any() end`
  * `:auto_ack_report` — automatically send `ReportResponse` on `poll_report/2` (default `true`)
  * `:name` — optional `GenServer` registration name
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) when is_list(opts) do
    case Keyword.get(opts, :address) do
      %Address{type: type} when type in [:single, :wildcard] ->
        {gen_opts, init_opts} = Keyword.split(opts, [:name])
        GenServer.start_link(__MODULE__, init_opts, gen_opts)

      _ ->
        {:error, :invalid_address}
    end
  end

  @doc "Sets or clears the optional `TimeTag` attached to outgoing APDU requests."
  @spec set_time_tag(GenServer.server(), APDU.time_tag()) :: :ok | {:error, term()}
  def set_time_tag(session, time_tag),
    do: GenServer.call(session, {:set_time_tag, time_tag})

  @doc "Sends a CONNECT-Request and returns the negotiated association parameters."
  @spec connect(GenServer.server(), keyword(), pos_integer()) ::
          request_result({:connect, Connect.connect_result()})
  def connect(session, opts \\ [], timeout \\ 5_000),
    do: GenServer.call(session, {:client, :connect, [opts, timeout]}, timeout + 1_000)

  @doc "Sends a RELEASE-Request to close the application association."
  @spec release(GenServer.server(), pos_integer()) :: request_result({:release, byte()})
  def release(session, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :release, [timeout]}, timeout + 1_000)

  @doc "Sends a LINK-Request (`:login`, `:heartbeat`, or `:logout`) with a 10-byte `date_time`."
  @spec link_request(
          GenServer.server(),
          Link.link_type(),
          0..65_535,
          <<_::80>>,
          pos_integer()
        ) :: request_result({:link, Link.response()})
  def link_request(session, type, heartbeat, request_time, timeout \\ 5_000) do
    GenServer.call(
      session,
      {:client, :link_request, [type, heartbeat, request_time, timeout]},
      timeout + 1_000
    )
  end

  @doc "Reads a four-byte OAD."
  @spec get(GenServer.server(), binary(), pos_integer()) ::
          request_result({:data, term()} | {:dar, byte()})
  def get(session, oad, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :get, [oad, timeout]}, timeout + 1_000)

  @doc "Reads a numeric OAD and scales it using `ObjectId` metadata and optional CT/PT ratios."
  @spec get_scaled(
          GenServer.server(),
          binary() | non_neg_integer() | String.t(),
          keyword(),
          pos_integer()
        ) :: request_result({:scaled, float(), ObjectId.Info.t() | nil} | {:dar, byte()})
  def get_scaled(session, oad, opts \\ [], timeout \\ 5_000),
    do: GenServer.call(session, {:client, :get_scaled, [oad, opts, timeout]}, timeout + 1_000)

  @doc "Reads a list of four-byte OADs."
  @spec get_list(GenServer.server(), [binary()], pos_integer()) ::
          request_result({:list, [{binary(), {:data, term()} | {:dar, byte()}}]})
  def get_list(session, oads, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :get_list, [oads, timeout]}, timeout + 1_000)

  @doc "Reads a record object using an RSD row selector and RCSD column list."
  @spec get_record(GenServer.server(), binary(), term(), list(), pos_integer()) ::
          request_result({:record, APDU.record_result()})
  def get_record(session, oad, rsd, rcsd, timeout \\ 5_000) do
    GenServer.call(
      session,
      {:client, :get_record, [oad, rsd, rcsd, timeout]},
      timeout + 1_000
    )
  end

  @doc "Reads a list of `{oad, rsd, rcsd}` record specifications."
  @spec get_record_list(GenServer.server(), [Get.record_spec()], pos_integer()) ::
          request_result({:record_list, [APDU.record_result()]})
  def get_record_list(session, specs, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :get_record_list, [specs, timeout]}, timeout + 1_000)

  @doc "Reads the next block of a segmented GET response."
  @spec get_next(GenServer.server(), 0..65_535, pos_integer()) ::
          request_result({:next, Get.next_response()})
  def get_next(session, block_number, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :get_next, [block_number, timeout]}, timeout + 1_000)

  @doc "Automatically fetches and merges all remaining `GetRequestNext` blocks."
  @spec get_all_next(GenServer.server(), keyword(), pos_integer()) ::
          request_result(
            {:normals, [APDU.normal_item()]}
            | {:records, [APDU.record_result()]}
            | {:dar, byte()}
          )
  def get_all_next(session, opts \\ [], timeout \\ 5_000),
    do: GenServer.call(session, {:client, :get_all_next, [opts, timeout]}, :infinity)

  @doc "Requests the MD5 digest of a four-byte OAD value."
  @spec get_md5(GenServer.server(), binary(), pos_integer()) ::
          request_result({:md5, binary()} | {:dar, byte()})
  def get_md5(session, oad, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :get_md5, [oad, timeout]}, timeout + 1_000)

  @doc "Writes one A-XDR value to a four-byte OAD."
  @spec set(GenServer.server(), binary(), term(), pos_integer()) :: request_result({:dar, byte()})
  def set(session, oad, value, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :set, [oad, value, timeout]}, timeout + 1_000)

  @doc "Writes a list of `{oad, value}` pairs."
  @spec set_list(GenServer.server(), [{binary(), term()}], pos_integer()) ::
          request_result({:list, [{binary(), {:dar, byte()}}]})
  def set_list(session, items, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :set_list, [items, timeout]}, timeout + 1_000)

  @doc "Executes SET-ThenGetNormalList for `[{set_oad, value, read_oad, delay_s}]`."
  @spec set_then_get(
          GenServer.server(),
          [{<<_::32>>, term(), <<_::32>>, byte()}],
          pos_integer()
        ) :: request_result({:then_get_list, list()})
  def set_then_get(session, items, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :set_then_get, [items, timeout]}, timeout + 1_000)

  @doc "Invokes one four-byte OMD with an A-XDR parameter."
  @spec action(GenServer.server(), binary(), term(), pos_integer()) ::
          request_result(Action.action_result())
  def action(session, omd, param, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :action, [omd, param, timeout]}, timeout + 1_000)

  @doc "Invokes a list of `{omd, param}` pairs."
  @spec action_list(GenServer.server(), [{binary(), term()}], pos_integer()) ::
          request_result({:list, [{binary(), Action.action_result()}]})
  def action_list(session, items, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :action_list, [items, timeout]}, timeout + 1_000)

  @doc "Executes ACTION-ThenGetNormalList for `[{omd, param, read_oad, delay_s}]`."
  @spec action_then_get(
          GenServer.server(),
          [{<<_::32>>, term(), <<_::32>>, byte()}],
          pos_integer()
        ) :: request_result({:then_get_list, list()})
  def action_then_get(session, items, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :action_then_get, [items, timeout]}, timeout + 1_000)

  @doc "Sends a ProxyGetRequestList (0x09 0x01)."
  @spec proxy_get_list(
          GenServer.server(),
          0..65_535,
          [Proxy.proxy_get_target()],
          pos_integer()
        ) :: request_result({:proxy_get_list, list()})
  def proxy_get_list(session, total_timeout, targets, timeout \\ 5_000) do
    GenServer.call(
      session,
      {:client, :proxy_get_list, [total_timeout, targets, timeout]},
      timeout + 1_000
    )
  end

  @doc "Sends a ProxyGetRequestRecord (0x09 0x02)."
  @spec proxy_get_record(
          GenServer.server(),
          0..65_535,
          binary(),
          <<_::32>>,
          term(),
          list(),
          pos_integer()
        ) :: request_result({:proxy_get_record, {binary(), APDU.record_result()}})
  def proxy_get_record(session, proxy_timeout, tsa, oad, rsd, rcsd, timeout \\ 5_000) do
    GenServer.call(
      session,
      {:client, :proxy_get_record, [proxy_timeout, tsa, oad, rsd, rcsd, timeout]},
      timeout + 1_000
    )
  end

  @doc "Sends a ProxySetRequestList (0x09 0x03)."
  @spec proxy_set_list(
          GenServer.server(),
          0..65_535,
          [Proxy.proxy_set_target()],
          pos_integer()
        ) :: request_result({:proxy_set_list, list()})
  def proxy_set_list(session, total_timeout, targets, timeout \\ 5_000) do
    GenServer.call(
      session,
      {:client, :proxy_set_list, [total_timeout, targets, timeout]},
      timeout + 1_000
    )
  end

  @doc "Sends a ProxySetThenGetRequestList (0x09 0x04)."
  @spec proxy_set_then_get_list(
          GenServer.server(),
          0..65_535,
          [Proxy.proxy_then_get_target()],
          pos_integer()
        ) :: request_result({:proxy_set_then_get_list, list()})
  def proxy_set_then_get_list(session, total_timeout, targets, timeout \\ 5_000) do
    GenServer.call(
      session,
      {:client, :proxy_set_then_get_list, [total_timeout, targets, timeout]},
      timeout + 1_000
    )
  end

  @doc "Sends a ProxyActionRequestList (0x09 0x05)."
  @spec proxy_action_list(
          GenServer.server(),
          0..65_535,
          [Proxy.proxy_set_target()],
          pos_integer()
        ) :: request_result({:proxy_action_list, list()})
  def proxy_action_list(session, total_timeout, targets, timeout \\ 5_000) do
    GenServer.call(
      session,
      {:client, :proxy_action_list, [total_timeout, targets, timeout]},
      timeout + 1_000
    )
  end

  @doc "Sends a ProxyActionThenGetRequestList (0x09 0x06)."
  @spec proxy_action_then_get_list(
          GenServer.server(),
          0..65_535,
          [Proxy.proxy_then_get_target()],
          pos_integer()
        ) :: request_result({:proxy_action_then_get_list, list()})
  def proxy_action_then_get_list(session, total_timeout, targets, timeout \\ 5_000) do
    GenServer.call(
      session,
      {:client, :proxy_action_then_get_list, [total_timeout, targets, timeout]},
      timeout + 1_000
    )
  end

  @doc "Sends a ProxyTransCommandRequest (0x09 0x07)."
  @spec proxy_trans_command(
          GenServer.server(),
          <<_::32>>,
          Proxy.comdcb(),
          0..65_535,
          0..65_535,
          binary(),
          pos_integer()
        ) :: request_result({:trans_data, binary()} | {:dar, byte()})
  def proxy_trans_command(
        session,
        port_oad,
        comdcb,
        frame_timeout_s,
        byte_timeout_ms,
        command,
        timeout \\ 5_000
      ) do
    GenServer.call(
      session,
      {:client, :proxy_trans_command,
       [port_oad, comdcb, frame_timeout_s, byte_timeout_ms, command, timeout]},
      timeout + 1_000
    )
  end

  @doc "Sends a ProxyInnerTransCommandRequest (0x09 0x08, DL/T 698.45—2026)."
  @spec proxy_inner_trans_command(GenServer.server(), [Proxy.inner_command()], pos_integer()) ::
          request_result({:proxy_inner_trans, list()})
  def proxy_inner_trans_command(session, commands, timeout \\ 5_000) do
    GenServer.call(
      session,
      {:client, :proxy_inner_trans_command, [commands, timeout]},
      timeout + 1_000
    )
  end

  @doc "Sends a DL/T 698.45—2026 COMPACT-GET Normal (0x45 0x01)."
  @spec compact_get(GenServer.server(), <<_::32>>, pos_integer()) ::
          request_result(Compact.get_result())
  def compact_get(session, oad, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :compact_get, [oad, timeout]}, timeout + 1_000)

  @doc "Sends a DL/T 698.45—2026 COMPACT-GET NormalList (0x45 0x02)."
  @spec compact_get_list(GenServer.server(), [<<_::32>>], pos_integer()) ::
          request_result({:compact_list, [Compact.get_result()]})
  def compact_get_list(session, oads, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :compact_get_list, [oads, timeout]}, timeout + 1_000)

  @doc "Sends a DL/T 698.45—2026 COMPACT-GET Record (0x45 0x03)."
  @spec compact_get_record(GenServer.server(), <<_::32>>, term(), list(), pos_integer()) ::
          request_result({:compact_record, Compact.compact_record()})
  def compact_get_record(session, oad, rsd, rcsd, timeout \\ 5_000) do
    GenServer.call(
      session,
      {:client, :compact_get_record, [oad, rsd, rcsd, timeout]},
      timeout + 1_000
    )
  end

  @doc "Sends a DL/T 698.45—2026 COMPACT-SET Normal (0x46 0x01)."
  @spec compact_set(GenServer.server(), <<_::32>>, term(), pos_integer()) ::
          request_result({:dar, byte()})
  def compact_set(session, oad, value, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :compact_set, [oad, value, timeout]}, timeout + 1_000)

  @doc "Sends a DL/T 698.45—2026 COMPACT-SET NormalList (0x46 0x02)."
  @spec compact_set_list(GenServer.server(), [{<<_::32>>, term()}], pos_integer()) ::
          request_result({:compact_set_list, [{:dar, byte()}]})
  def compact_set_list(session, items, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :compact_set_list, [items, timeout]}, timeout + 1_000)

  @doc "Publishes a DL/T 698.45—2026 F3 message on `topic`."
  @spec publish(GenServer.server(), String.t(), term(), keyword(), pos_integer()) ::
          :ok | {:error, term()}
  def publish(session, topic, payload, opts \\ [], timeout \\ 5_000) do
    GenServer.call(session, {:oneway, :publish, [topic, payload, opts, timeout]}, timeout + 1_000)
  end

  @doc "Subscribes to a DL/T 698.45—2026 F3 topic filter."
  @spec subscribe(GenServer.server(), String.t(), keyword(), pos_integer()) ::
          :ok | {:error, term()}
  def subscribe(session, filter, opts \\ [], timeout \\ 5_000) do
    GenServer.call(session, {:oneway, :subscribe, [filter, opts, timeout]}, timeout + 1_000)
  end

  @doc "Waits for one incoming DL/T 698.45—2026 F3 publication frame."
  @spec poll_publication(GenServer.server(), pos_integer()) ::
          {:ok, Client.publication()} | {:error, term()}
  def poll_publication(session, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :receive_publication, [timeout]}, timeout + 1_000)

  @doc "Sends a DL/T 698.45—2026 JSON-encoded request and awaits a JSON response."
  @spec json_request(GenServer.server(), term(), pos_integer()) :: request_result(term())
  def json_request(session, term, timeout \\ 5_000),
    do: GenServer.call(session, {:client, :json_request, [term, timeout]}, timeout + 1_000)

  @doc "Waits for one unsolicited REPORT notification frame and dispatches it."
  @spec poll_report(GenServer.server(), pos_integer()) ::
          {:ok, Report.notification(), APDU.metadata()} | {:error, term()}
  def poll_report(session, timeout \\ 5_000),
    do: GenServer.call(session, {:poll_report, timeout}, timeout + 1_000)

  @doc """
  Closes the current transport and re-opens the session with its initial target,
  address, and `:client_options`. Returns `{:error, :busy}` while an active
  request is in flight.
  """
  @spec reconnect(GenServer.server(), timeout()) :: :ok | {:error, term()}
  def reconnect(session, timeout \\ 5_000),
    do: GenServer.call(session, :reconnect, timeout)

  @doc "Returns the FollowReport and TimeTag from the latest matched response."
  @spec last_response(GenServer.server()) :: map() | nil
  def last_response(session), do: GenServer.call(session, :last_response)

  @doc "Stops the session process and closes its underlying transport."
  @spec close(GenServer.server()) :: :ok
  def close(session), do: GenServer.stop(session, :normal)

  @impl true
  def init(opts) do
    target = Keyword.fetch!(opts, :target)
    address = Keyword.fetch!(opts, :address)
    client_opts = Keyword.get(opts, :client_options, [])

    case Client.open(target, address, client_opts) do
      {:ok, client} ->
        state = %{
          target: target,
          address: address,
          client_options: client_opts,
          client: client,
          active: Keyword.get(opts, :active, false),
          stop_on_close: Keyword.get(opts, :stop_on_close, false),
          in_flight: nil,
          heartbeat_interval_ms: Keyword.get(opts, :heartbeat_interval_ms),
          heartbeat_period_s: Keyword.get(opts, :heartbeat_period_s, 60),
          heartbeat_timer: nil,
          on_report: Keyword.get(opts, :on_report),
          auto_ack_report: Keyword.get(opts, :auto_ack_report, true)
        }

        {:ok, schedule_heartbeat(state)}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  @impl true
  def handle_call({op, _, _}, _from, %{in_flight: in_flight} = state)
      when op in [:client, :oneway] and not is_nil(in_flight) do
    {:reply, {:error, :busy}, state}
  end

  def handle_call({:set_time_tag, _}, _from, %{in_flight: in_flight} = state)
      when not is_nil(in_flight) do
    {:reply, {:error, :busy}, state}
  end

  def handle_call({:set_time_tag, time_tag}, _from, state) do
    case Client.set_time_tag(state.client, time_tag) do
      {:ok, client} -> {:reply, :ok, %{state | client: client}}
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end

  def handle_call({:oneway, fun, args}, _from, state) do
    case apply(Client, fun, [state.client | args]) do
      {:ok, client} -> {:reply, :ok, %{state | client: client}}
      {:error, reason, client} -> reply_or_stop({:error, reason}, %{state | client: client})
    end
  end

  def handle_call({:client, fun, args}, {caller, _tag}, %{active: true, in_flight: nil} = state) do
    session_pid = self()
    client = state.client
    req_ref = make_ref()

    {worker, monitor} =
      spawn_monitor(fn ->
        {outcome, updated_client} =
          case apply(Client, fun, [client | args]) do
            {:ok, result, updated} -> {{:ok, result}, updated}
            {:error, reason, updated} -> {{:error, reason}, updated}
          end

        send(session_pid, {:async_done, req_ref, outcome, updated_client})
      end)

    in_flight = %{ref: req_ref, worker: worker, monitor: monitor, caller: caller, op: fun}
    {:reply, :ok, %{state | in_flight: in_flight}}
  end

  def handle_call({:client, fun, args}, _from, state) do
    case apply(Client, fun, [state.client | args]) do
      {:ok, result, client} ->
        {:reply, {:ok, result}, %{state | client: client}}

      {:error, reason, client} ->
        reply_or_stop({:error, reason}, %{state | client: client})
    end
  end

  def handle_call({:poll_report, _timeout}, _from, %{in_flight: in_flight} = state)
      when not is_nil(in_flight) do
    {:reply, {:error, :busy}, state}
  end

  def handle_call({:poll_report, timeout}, _from, state) do
    case Connection.receive_frame(state.client.connection, timeout) do
      {:ok, frame, connection} ->
        handle_report_frame(frame, %{state.client | connection: connection}, state)

      {:error, reason, connection} ->
        reply_or_stop(
          {:error, reason},
          %{state | client: %{state.client | connection: connection}}
        )
    end
  end

  def handle_call(:reconnect, _from, %{in_flight: in_flight} = state)
      when not is_nil(in_flight) do
    {:reply, {:error, :busy}, state}
  end

  def handle_call(:reconnect, _from, state) do
    closed = Client.close(state.client)

    case Client.open(state.target, state.address, state.client_options) do
      {:ok, client} ->
        {:reply, :ok, schedule_heartbeat(%{state | client: client})}

      {:error, reason} ->
        {:reply, {:error, reason}, %{state | client: closed}}
    end
  end

  def handle_call(:last_response, _from, state) do
    {:reply, Client.last_response(state.client), state}
  end

  @impl true
  def handle_info(
        {:async_done, req_ref, outcome, updated_client},
        %{in_flight: %{ref: req_ref, monitor: monitor, caller: caller, op: op}} = state
      ) do
    Process.demonitor(monitor, [:flush])
    if is_pid(caller), do: send(caller, {:ex_dlt698_45, %{op: op}, outcome})

    next_state = %{state | client: updated_client, in_flight: nil}

    next_state =
      if op == :heartbeat and outcome != {:error, :closed},
        do: schedule_heartbeat(next_state),
        else: next_state

    noreply_or_stop(outcome, next_state)
  end

  def handle_info(
        {:DOWN, monitor, :process, _pid, reason},
        %{in_flight: %{monitor: monitor, caller: caller, op: op}} = state
      ) do
    if is_pid(caller),
      do: send(caller, {:ex_dlt698_45, %{op: op}, {:error, {:worker_exited, reason}}})

    next_state = %{state | in_flight: nil}
    next_state = if op == :heartbeat, do: schedule_heartbeat(next_state), else: next_state
    {:noreply, next_state}
  end

  def handle_info(:heartbeat, %{in_flight: in_flight} = state) when not is_nil(in_flight) do
    {:noreply, schedule_heartbeat(%{state | heartbeat_timer: nil})}
  end

  def handle_info(:heartbeat, %{active: true, in_flight: nil} = state) do
    session_pid = self()
    client = state.client
    period = state.heartbeat_period_s
    now = current_date_time()
    req_ref = make_ref()

    {worker, monitor} =
      spawn_monitor(fn ->
        {outcome, updated_client} =
          case Client.link_request(client, :heartbeat, period, now) do
            {:ok, result, updated} -> {{:ok, result}, updated}
            {:error, reason, updated} -> {{:error, reason}, updated}
          end

        send(session_pid, {:async_done, req_ref, outcome, updated_client})
      end)

    in_flight = %{ref: req_ref, worker: worker, monitor: monitor, caller: nil, op: :heartbeat}
    {:noreply, %{state | in_flight: in_flight, heartbeat_timer: nil}}
  end

  def handle_info(:heartbeat, state) do
    now = current_date_time()

    {outcome, client} =
      case Client.link_request(state.client, :heartbeat, state.heartbeat_period_s, now) do
        {:ok, result, updated} -> {{:ok, result}, updated}
        {:error, reason, updated} -> {{:error, reason}, updated}
      end

    next_state = %{state | client: client, heartbeat_timer: nil}

    next_state =
      if outcome != {:error, :closed}, do: schedule_heartbeat(next_state), else: next_state

    noreply_or_stop(outcome, next_state)
  end

  @impl true
  def terminate(_reason, state) do
    case state.in_flight do
      %{worker: worker, monitor: monitor} ->
        Process.demonitor(monitor, [:flush])
        Process.exit(worker, :kill)

      nil ->
        :ok
    end

    Client.close(state.client)
    :ok
  end

  defp reply_or_stop({:error, :closed} = reply, %{stop_on_close: true} = state),
    do: {:stop, :closed, reply, state}

  defp reply_or_stop(reply, state), do: {:reply, reply, state}

  defp noreply_or_stop({:error, :closed}, %{stop_on_close: true} = state),
    do: {:stop, :closed, state}

  defp noreply_or_stop(_outcome, state), do: {:noreply, state}

  defp handle_report_frame(frame, client, state) do
    with {:ok, notification, metadata} <- Report.decode_notification(frame.payload),
         {:ok, client} <- maybe_ack_report(client, notification, state.auto_ack_report) do
      if is_function(state.on_report, 2), do: state.on_report.(notification, metadata)
      {:reply, {:ok, notification, metadata}, %{state | client: client}}
    else
      {:error, reason} ->
        reply_or_stop({:error, reason}, %{state | client: client})
    end
  end

  defp schedule_heartbeat(%{heartbeat_interval_ms: ms, heartbeat_timer: ref} = state)
       when is_integer(ms) and ms > 0 do
    if ref, do: Process.cancel_timer(ref)
    %{state | heartbeat_timer: Process.send_after(self(), :heartbeat, ms)}
  end

  defp schedule_heartbeat(state), do: state

  defp maybe_ack_report(client, _notification, false), do: {:ok, client}

  defp maybe_ack_report(client, notification, true) do
    ack_payload =
      case notification do
        {:list, piid, items} ->
          Report.encode_response_list(piid, Enum.map(items, &elem(&1, 0)))

        {:record_list, piid, records} ->
          Report.encode_response_record_list(piid, Enum.map(records, & &1.oad))

        {:trans_data, piid, _oad, _chunks} ->
          Report.encode_response_trans_data(piid)
      end

    {:ok, payload} = ack_payload

    frame =
      case client.version do
        2017 ->
          %Frame{version: 2017, control: 0x43, address: client.address, payload: payload}

        2026 ->
          %Frame{
            version: 2026,
            control: 0x04,
            management: %Management{sequence: client.sequence},
            address: client.address,
            payload: payload
          }
      end

    with :ok <- Connection.send_frame(client.connection, frame) do
      {:ok, %{client | sequence: rem(client.sequence + 1, 256)}}
    end
  end

  defp current_date_time do
    {{y, m, d}, {h, min, s}} = :calendar.universal_time()
    dow = rem(:calendar.day_of_the_week({y, m, d}), 7)
    <<y::16, m, d, dow, h, min, s, 0::16>>
  end
end
