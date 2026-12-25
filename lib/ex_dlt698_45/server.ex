defmodule ExDlt69845.Server do
  @moduledoc """
  Lightweight OTP TCP server for DL/T 698.45 (2017 and 2026) device simulation,
  integration testing, and managed object serving.

  Supports connection governance (`:max_clients`, `:idle_timeout_ms`), clean
  shutdown of all active client sockets, address filtering (single/wildcard/broadcast),
  write protection (`:write_mode` `:memory | :read_only | :callback`), atomic batch
  updates (`put_objects/2`), 2026 QoS 1/2 confirmation, 2026 COMPACT-GET/SET,
  2026 JSON handler (`:json_handler`), 2026 F3 Publish/Subscribe fan-out
  (`publish/4`), sanitized runtime inspection (`state/1`), and
  `[:ex_dlt698_45, :server, :service]` telemetry.
  """
  use GenServer
  import Bitwise

  alias ExDlt69845.APDU.{Data, Link}
  alias ExDlt69845.{Codec, Frame, Framer, PubSub, Telemetry}
  alias ExDlt69845.Codec.JSON
  alias ExDlt69845.Frame.{Address, Management}
  alias ExDlt69845.Link.QoS

  @default_address %Address{server: <<0, 0, 0, 0, 0, 0>>}

  @doc "Starts a TCP DL/T 698.45 server."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) when is_list(opts) do
    max_clients = Keyword.get(opts, :max_clients, 16)
    idle_timeout_ms = Keyword.get(opts, :idle_timeout_ms, :infinity)
    write_mode = Keyword.get(opts, :write_mode, :memory)

    with :ok <- validate_server_options(max_clients, idle_timeout_ms, write_mode) do
      {gen_opts, init_opts} = Keyword.split(opts, [:name])
      GenServer.start_link(__MODULE__, init_opts, gen_opts)
    end
  end

  @doc "Returns the bound TCP port."
  @spec port(GenServer.server()) :: :inet.port_number()
  def port(server), do: GenServer.call(server, :port)

  @doc "Sets an object value by 4-byte OAD."
  @spec put_object(GenServer.server(), <<_::32>>, term()) :: :ok
  def put_object(server, <<_::32>> = oad, value),
    do: GenServer.call(server, {:put_object, oad, value})

  @doc "Atomically merges a map or list of `{oad, value}` entries into the object store."
  @spec put_objects(GenServer.server(), Enumerable.t()) :: :ok
  def put_objects(server, entries) when is_map(entries) or is_list(entries) do
    GenServer.call(server, {:put_objects, Map.new(entries)})
  end

  @doc "Reads an object value by 4-byte OAD."
  @spec get_object(GenServer.server(), <<_::32>>) :: {:ok, term()} | :error
  def get_object(server, <<_::32>> = oad), do: GenServer.call(server, {:get_object, oad})

  @doc """
  Publishes a DL/T 698.45—2026 F3 message on `topic` to all connected clients whose
  subscribed topic filters match. Returns the number of notified clients.
  """
  @spec publish(GenServer.server(), String.t(), term(), keyword()) ::
          {:ok, non_neg_integer()} | {:error, atom()}
  def publish(server, topic, payload, opts \\ []) when is_binary(topic) and is_list(opts) do
    with {:ok, frame} <- PubSub.publish_frame(topic, payload, opts),
         {:ok, wire} <- Codec.encode(frame) do
      {:ok, GenServer.call(server, {:publish, topic, wire, nil})}
    end
  end

  @doc "Returns a sanitized runtime state summary of the server."
  @spec state(GenServer.server()) :: map()
  def state(server), do: GenServer.call(server, :get_state)

  @doc "Stops the server and closes the listening and all active client sockets."
  @spec stop(GenServer.server()) :: :ok
  def stop(server), do: GenServer.stop(server, :normal)

  @impl true
  def init(opts) do
    ip = Keyword.get(opts, :ip, {127, 0, 0, 1})
    port = Keyword.get(opts, :port, 0)
    address = Keyword.get(opts, :address, @default_address)
    objects = Keyword.get(opts, :objects, %{})
    action_handler = Keyword.get(opts, :action_handler)
    record_handler = Keyword.get(opts, :record_handler)
    json_handler = Keyword.get(opts, :json_handler)
    max_clients = Keyword.get(opts, :max_clients, 16)
    idle_timeout_ms = Keyword.get(opts, :idle_timeout_ms, :infinity)
    write_mode = Keyword.get(opts, :write_mode, :memory)
    write_callback = Keyword.get(opts, :write_callback)
    telemetry_context = Telemetry.normalize_context(Keyword.get(opts, :telemetry_context))

    case :gen_tcp.listen(port, [:binary, active: false, reuseaddr: true, ip: ip]) do
      {:ok, listener} ->
        {:ok, bound_port} = :inet.port(listener)
        server_pid = self()
        acceptor = spawn_link(fn -> accept_loop(listener, server_pid, idle_timeout_ms) end)

        {:ok,
         %{
           listener: listener,
           port: bound_port,
           acceptor: acceptor,
           address: address,
           objects: objects,
           action_handler: action_handler,
           record_handler: record_handler,
           json_handler: json_handler,
           max_clients: max_clients,
           idle_timeout_ms: idle_timeout_ms,
           write_mode: write_mode,
           write_callback: write_callback,
           telemetry_context: telemetry_context,
           clients: %{},
           subscriptions: %{}
         }}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  defp validate_server_options(max_clients, idle_timeout_ms, write_mode) do
    valid_max? = is_integer(max_clients) and max_clients > 0

    valid_idle? =
      idle_timeout_ms == :infinity or (is_integer(idle_timeout_ms) and idle_timeout_ms > 0)

    valid_mode? = write_mode in [:memory, :read_only, :callback]

    if valid_max? and valid_idle? and valid_mode?,
      do: :ok,
      else: {:error, :invalid_server_options}
  end

  @impl true
  def handle_call(:port, _from, state), do: {:reply, state.port, state}

  def handle_call({:put_object, oad, value}, _from, state) do
    {:reply, :ok, %{state | objects: Map.put(state.objects, oad, value)}}
  end

  def handle_call({:put_objects, entries}, _from, state) do
    {:reply, :ok, %{state | objects: Map.merge(state.objects, entries)}}
  end

  def handle_call({:get_object, oad}, _from, state) do
    {:reply, Map.fetch(state.objects, oad), state}
  end

  def handle_call({:publish, topic, wire, sender_pid}, _from, state) do
    delivered = fanout_publication(state, topic, wire, sender_pid)
    {:reply, delivered, state}
  end

  def handle_call(:get_state, _from, state) do
    summary = %{
      port: state.port,
      address: Address.to_string(state.address),
      client_count: map_size(state.clients),
      max_clients: state.max_clients,
      idle_timeout_ms: state.idle_timeout_ms,
      write_mode: state.write_mode,
      object_count: map_size(state.objects)
    }

    {:reply, summary, state}
  end

  def handle_call({:register_client, pid, socket}, _from, state) do
    if map_size(state.clients) >= state.max_clients do
      {:reply, {:error, :max_clients_reached}, state}
    else
      ref = Process.monitor(pid)
      {:reply, :ok, %{state | clients: Map.put(state.clients, pid, {ref, socket})}}
    end
  end

  def handle_call({:dispatch, client_pid, frame}, _from, state) do
    started = System.monotonic_time()
    {reply_frame, next_state} = handle_request_frame(frame, client_pid, state)
    result = if match?({:ok, _}, reply_frame), do: :ok, else: {:error, :noreply}

    Telemetry.operation(
      [:server, :service],
      started,
      result,
      %{version: frame.version},
      %{},
      state.telemetry_context
    )

    {:reply, reply_frame, next_state}
  end

  @impl true
  def handle_info({:DOWN, _ref, :process, pid, _reason}, state) do
    {:noreply,
     %{
       state
       | clients: Map.delete(state.clients, pid),
         subscriptions: Map.delete(state.subscriptions, pid)
     }}
  end

  @impl true
  def terminate(_reason, state) do
    :gen_tcp.close(state.listener)

    Enum.each(state.clients, fn {pid, {ref, socket}} ->
      Process.demonitor(ref, [:flush])
      :gen_tcp.close(socket)
      Process.exit(pid, :shutdown)
    end)

    :ok
  end

  defp accept_loop(listener, server_pid, idle_timeout_ms) do
    case :gen_tcp.accept(listener) do
      {:ok, socket} ->
        pid =
          spawn(fn ->
            receive do
              :ready -> client_loop(socket, Framer.new(), QoS.new(), server_pid, idle_timeout_ms)
              :reject -> :gen_tcp.close(socket)
            end
          end)

        case GenServer.call(server_pid, {:register_client, pid, socket}) do
          :ok ->
            :ok = :gen_tcp.controlling_process(socket, pid)
            send(pid, :ready)

          {:error, :max_clients_reached} ->
            send(pid, :reject)
        end

        accept_loop(listener, server_pid, idle_timeout_ms)

      {:error, _} ->
        :ok
    end
  end

  defp client_loop(socket, framer, qos, server_pid, idle_timeout_ms) do
    case :gen_tcp.recv(socket, 0, idle_timeout_ms) do
      {:ok, chunk} ->
        {frames, framer} = Framer.feed(framer, chunk)

        qos =
          Enum.reduce(frames, qos, fn frame, acc_qos ->
            process_client_frame(frame, socket, acc_qos, server_pid)
          end)

        client_loop(socket, framer, qos, server_pid, idle_timeout_ms)

      {:error, _} ->
        :gen_tcp.close(socket)
    end
  end

  defp process_client_frame(
         %Frame{version: 2026, management: %Management{qos: q}} = frame,
         socket,
         qos,
         server_pid
       )
       when q in [1, 2] do
    case QoS.handle_incoming(qos, frame) do
      {:deliver, delivered, ack, next_qos} ->
        if ack, do: send_frame(socket, ack)
        dispatch_client_frame(delivered, socket, server_pid)
        next_qos

      {tag, ack, next_qos} when tag in [:hold, :duplicate] ->
        send_frame(socket, ack)
        next_qos

      {:ignored, next_qos} ->
        next_qos
    end
  end

  defp process_client_frame(frame, socket, qos, server_pid) do
    dispatch_client_frame(frame, socket, server_pid)
    qos
  end

  defp dispatch_client_frame(frame, socket, server_pid) do
    case GenServer.call(server_pid, {:dispatch, self(), frame}) do
      {:ok, response_frame} -> send_frame(socket, response_frame)
      :noreply -> :ok
    end
  end

  defp send_frame(socket, frame) do
    with {:ok, wire} <- Codec.encode(frame) do
      :gen_tcp.send(socket, wire)
    end
  end

  defp handle_request_frame(
         %Frame{version: 2026, pubsub: {:subscribe, filter}},
         client_pid,
         state
       ) do
    filters = state.subscriptions |> Map.get(client_pid, MapSet.new()) |> MapSet.put(filter)
    {:noreply, %{state | subscriptions: Map.put(state.subscriptions, client_pid, filters)}}
  end

  defp handle_request_frame(
         %Frame{version: 2026, pubsub: {:publish, topic}} = frame,
         client_pid,
         state
       ) do
    outbound = %{frame | management: %Management{qos: 0, sequence: frame.management.sequence}}

    with {:ok, wire} <- Codec.encode(outbound) do
      fanout_publication(state, topic, wire, client_pid)
    end

    {:noreply, state}
  end

  defp handle_request_frame(
         %Frame{version: 2026, control: control} = frame,
         _client_pid,
         state
       )
       when control >>> 5 == 2 do
    handle_json_frame(frame, state)
  end

  defp handle_request_frame(frame, _client_pid, state) do
    case address_target_mode(frame.address, state.address) do
      :ignore ->
        {:noreply, state}

      :broadcast ->
        # Broadcast requests may mutate state (e.g. time sync) but must not reply.
        case dispatch_apdu(frame.payload, state) do
          {:ok, _payload, _kind, next_state} -> {:noreply, next_state}
          :noreply -> {:noreply, state}
        end

      :reply ->
        case dispatch_apdu(frame.payload, state) do
          {:ok, response_payload, kind, next_state} ->
            {{:ok, build_response_frame(frame, state.address, kind, response_payload)},
             next_state}

          :noreply ->
            {:noreply, state}
        end
    end
  end

  defp handle_json_frame(frame, %{json_handler: handler} = state) when is_function(handler, 1) do
    with {:ok, parsed} <- JSON.decode(frame.payload),
         {:ok, reply_term} <- handler.(parsed),
         {:ok, reply_frame} <-
           JSON.build_frame(reply_term,
             address: %{
               state.address
               | client: if(frame.address, do: frame.address.client, else: 0)
             },
             sequence: frame.management.sequence,
             service_type: :notify
           ) do
      {{:ok, reply_frame}, state}
    else
      _ -> {:noreply, state}
    end
  end

  defp handle_json_frame(_frame, state), do: {:noreply, state}

  defp fanout_publication(state, topic, wire, sender_pid) do
    Enum.reduce(state.subscriptions, 0, fn {pid, filters}, count ->
      if pid != sender_pid and Enum.any?(filters, &PubSub.topic_matches?(&1, topic)) do
        deliver_publication(state.clients, pid, wire, count)
      else
        count
      end
    end)
  end

  defp deliver_publication(clients, pid, wire, count) do
    {_ref, socket} = Map.fetch!(clients, pid)
    _ = :gen_tcp.send(socket, wire)
    count + 1
  end

  defp address_target_mode(nil, _server_addr), do: :reply
  defp address_target_mode(%Address{type: :broadcast}, _server_addr), do: :broadcast

  defp address_target_mode(
         %Address{type: :single, server: req_server, logical: logical},
         %Address{server: srv_server, logical: logical}
       )
       when req_server == srv_server,
       do: :reply

  defp address_target_mode(
         %Address{type: :wildcard, server: pattern, logical: logical},
         %Address{server: srv_server, logical: logical}
       )
       when byte_size(pattern) == byte_size(srv_server) do
    if wildcard_match?(pattern, srv_server), do: :reply, else: :ignore
  end

  defp address_target_mode(_, _), do: :ignore

  defp wildcard_match?(<<>>, <<>>), do: true

  defp wildcard_match?(<<ph::4, pl::4, prest::binary>>, <<sh::4, sl::4, srest::binary>>) do
    (ph == 0xA or ph == sh) and (pl == 0xA or pl == sl) and wildcard_match?(prest, srest)
  end

  defp build_response_frame(%Frame{version: 2017} = req, server_addr, kind, payload) do
    control = if kind == :link, do: 0xC1, else: 0xC3
    client_ca = if req.address, do: req.address.client, else: 0

    %Frame{
      version: 2017,
      control: control,
      address: %{server_addr | client: client_ca},
      payload: payload
    }
  end

  defp build_response_frame(%Frame{version: 2026} = req, server_addr, _kind, payload) do
    seq = if req.management, do: req.management.sequence, else: 0
    client_ca = if req.address, do: req.address.client, else: 0

    %Frame{
      version: 2026,
      control: 0x07,
      management: %Management{qos: 0, sequence: seq},
      address: %{server_addr | client: client_ca},
      payload: payload
    }
  end

  defp dispatch_apdu(<<0x01, _::binary>> = payload, state) do
    case Link.decode_request(payload) do
      {:ok, %{piid: piid, request_time: req_time}} ->
        now = current_date_time()

        {:ok, resp} =
          Link.encode_response(piid, %{
            clock_trusted?: true,
            result: 0,
            request_time: req_time,
            received_time: now,
            response_time: now
          })

        {:ok, resp, :link, state}

      _ ->
        :noreply
    end
  end

  defp dispatch_apdu(
         <<0x02, piid, version::16, proto::binary-size(8), func::binary-size(16), max_send::16,
           max_recv::16, max_win, max_apdu::16, timeout::32, _rest::binary>>,
         state
       ) do
    factory = <<"EX69", "0100", "261225", "0100", "261225", 0::64>>

    resp =
      <<0x82, piid &&& 0x3F, factory::binary, version::16, proto::binary, func::binary,
        max_send::16, max_recv::16, max_win, max_apdu::16, timeout::32, 0, 0, 0, 0>>

    {:ok, resp, :app, state}
  end

  defp dispatch_apdu(<<0x03, piid, _rest::binary>>, state) do
    {:ok, <<0x83, piid &&& 0x3F, 0, 0, 0>>, :app, state}
  end

  defp dispatch_apdu(<<0x05, 1, piid, oad::binary-size(4), _rest::binary>>, state) do
    result = encode_lookup(state.objects, oad)
    {:ok, <<0x85, 1, piid &&& 0x3F, oad::binary, result::binary, 0, 0>>, :app, state}
  end

  defp dispatch_apdu(<<0x05, 2, piid, rest::binary>>, state) do
    with {:ok, count, rest} <- Data.length_prefix(rest),
         true <- count * 4 <= byte_size(rest) do
      {oad_bytes, _} = :erlang.split_binary(rest, count * 4)

      items =
        for <<oad::binary-size(4) <- oad_bytes>> do
          [oad, encode_lookup(state.objects, oad)]
        end

      resp =
        IO.iodata_to_binary([
          <<0x85, 2, piid &&& 0x3F>>,
          Data.encode_length(count),
          items,
          <<0, 0>>
        ])

      {:ok, resp, :app, state}
    else
      _ -> {:ok, <<0xEE, piid &&& 0x3F, 1, 0, 0>>, :app, state}
    end
  end

  defp dispatch_apdu(<<0x05, 3, piid, oad::binary-size(4), rest::binary>>, state) do
    with {:ok, rsd, rest} <- Data.decode_rsd(rest),
         {:ok, rcsd, _tail} <- Data.decode_rcsd(rest),
         {:ok, rcsd_bin} <- Data.encode_rcsd(rcsd) do
      body =
        if is_function(state.record_handler, 3) do
          encode_record_reply(state.record_handler.(oad, rsd, rcsd))
        else
          <<0, 4>>
        end

      resp =
        IO.iodata_to_binary([<<0x85, 3, piid &&& 0x3F>>, oad, rcsd_bin, body, <<0, 0>>])

      {:ok, resp, :app, state}
    else
      _ -> {:ok, <<0xEE, piid &&& 0x3F, 1, 0, 0>>, :app, state}
    end
  end

  defp dispatch_apdu(<<0x06, 1, piid, oad::binary-size(4), rest::binary>>, state) do
    case Data.decode(rest) do
      {:ok, value, _tail} ->
        {dar, next_state} = apply_write(oad, value, state)
        {:ok, <<0x86, 1, piid &&& 0x3F, oad::binary, dar, 0, 0>>, :app, next_state}

      {:error, _} ->
        {:ok, <<0x86, 1, piid &&& 0x3F, oad::binary, 7, 0, 0>>, :app, state}
    end
  end

  defp dispatch_apdu(<<0x06, 2, piid, rest::binary>>, state) do
    with {:ok, count, rest} <- Data.length_prefix(rest),
         {:ok, results, next_state} <- apply_set_list(rest, count, state, []) do
      resp =
        IO.iodata_to_binary([
          <<0x86, 2, piid &&& 0x3F>>,
          Data.encode_length(count),
          results,
          <<0, 0>>
        ])

      {:ok, resp, :app, next_state}
    else
      _ -> {:ok, <<0xEE, piid &&& 0x3F, 1, 0, 0>>, :app, state}
    end
  end

  defp dispatch_apdu(<<0x07, 1, piid, omd::binary-size(4), rest::binary>>, state) do
    case Data.decode(rest) do
      {:ok, param, _tail} ->
        encoded = run_action(omd, param, state)
        {:ok, IO.iodata_to_binary([<<0x87, 1, piid &&& 0x3F>>, encoded, <<0, 0>>]), :app, state}

      {:error, _} ->
        {:ok, <<0x87, 1, piid &&& 0x3F, omd::binary, 7, 0, 0, 0>>, :app, state}
    end
  end

  defp dispatch_apdu(<<0x07, 2, piid, rest::binary>>, state) do
    with {:ok, count, rest} <- Data.length_prefix(rest),
         {:ok, results} <- apply_action_list(rest, count, state, []) do
      resp =
        IO.iodata_to_binary([
          <<0x87, 2, piid &&& 0x3F>>,
          Data.encode_length(count),
          results,
          <<0, 0>>
        ])

      {:ok, resp, :app, state}
    else
      _ -> {:ok, <<0xEE, piid &&& 0x3F, 1, 0, 0>>, :app, state}
    end
  end

  defp dispatch_apdu(<<0x45, 1, piid, oad::binary-size(4), _rest::binary>>, state) do
    result = encode_lookup(state.objects, oad)
    {:ok, <<0xC5, 1, piid &&& 0x3F, result::binary, 0, 0>>, :app, state}
  end

  defp dispatch_apdu(<<0x45, 2, piid, rest::binary>>, state) do
    with {:ok, count, rest} <- Data.length_prefix(rest),
         true <- count * 4 <= byte_size(rest) do
      {oad_bytes, _} = :erlang.split_binary(rest, count * 4)
      items = for <<oad::binary-size(4) <- oad_bytes>>, do: encode_lookup(state.objects, oad)

      resp =
        IO.iodata_to_binary([
          <<0xC5, 2, piid &&& 0x3F>>,
          Data.encode_length(count),
          items,
          <<0, 0>>
        ])

      {:ok, resp, :app, state}
    else
      _ -> {:ok, <<0xEE, piid &&& 0x3F, 1, 0, 0>>, :app, state}
    end
  end

  defp dispatch_apdu(<<0x45, 3, piid, oad::binary-size(4), rest::binary>>, state) do
    with {:ok, rsd, rest} <- Data.decode_rsd(rest),
         {:ok, rcsd, _tail} <- Data.decode_rcsd(rest) do
      body =
        if is_function(state.record_handler, 3) do
          encode_record_reply(state.record_handler.(oad, rsd, rcsd))
        else
          <<0, 4>>
        end

      {:ok, IO.iodata_to_binary([<<0xC5, 3, piid &&& 0x3F>>, body, <<0, 0>>]), :app, state}
    else
      _ -> {:ok, <<0xEE, piid &&& 0x3F, 1, 0, 0>>, :app, state}
    end
  end

  defp dispatch_apdu(<<0x46, 1, piid, oad::binary-size(4), rest::binary>>, state) do
    case Data.decode(rest) do
      {:ok, value, _tail} ->
        {dar, next_state} = apply_write(oad, value, state)
        {:ok, <<0xC6, 1, piid &&& 0x3F, dar, 0, 0>>, :app, next_state}

      {:error, _} ->
        {:ok, <<0xC6, 1, piid &&& 0x3F, 7, 0, 0>>, :app, state}
    end
  end

  defp dispatch_apdu(<<0x46, 2, piid, rest::binary>>, state) do
    with {:ok, count, rest} <- Data.length_prefix(rest),
         {:ok, dars, next_state} <- apply_compact_set_list(rest, count, state, []) do
      resp =
        IO.iodata_to_binary([
          <<0xC6, 2, piid &&& 0x3F>>,
          Data.encode_length(count),
          dars,
          <<0, 0>>
        ])

      {:ok, resp, :app, next_state}
    else
      _ -> {:ok, <<0xEE, piid &&& 0x3F, 1, 0, 0>>, :app, state}
    end
  end

  defp dispatch_apdu(<<tag, _sub, piid, _::binary>>, state)
       when tag in [0x05, 0x06, 0x07, 0x08, 0x09, 0x45, 0x46, 0x49] do
    {:ok, <<0xEE, piid &&& 0x3F, 2, 0, 0>>, :app, state}
  end

  defp dispatch_apdu(<<_tag, piid, _::binary>>, state) do
    {:ok, <<0xEE, piid &&& 0x3F, 2, 0, 0>>, :app, state}
  end

  defp dispatch_apdu(_, _state), do: :noreply

  defp apply_set_list(_rest, 0, state, acc), do: {:ok, Enum.reverse(acc), state}

  defp apply_set_list(<<oad::binary-size(4), rest::binary>>, count, state, acc) do
    case Data.decode(rest) do
      {:ok, value, next_rest} ->
        {dar, next_state} = apply_write(oad, value, state)
        apply_set_list(next_rest, count - 1, next_state, [<<oad::binary, dar>> | acc])

      {:error, _} ->
        :error
    end
  end

  defp apply_set_list(_, _, _, _), do: :error

  defp apply_compact_set_list(_rest, 0, state, acc), do: {:ok, Enum.reverse(acc), state}

  defp apply_compact_set_list(<<oad::binary-size(4), rest::binary>>, count, state, acc) do
    case Data.decode(rest) do
      {:ok, value, next_rest} ->
        {dar, next_state} = apply_write(oad, value, state)
        apply_compact_set_list(next_rest, count - 1, next_state, [dar | acc])

      {:error, _} ->
        :error
    end
  end

  defp apply_compact_set_list(_, _, _, _), do: :error

  defp apply_action_list(_rest, 0, _state, acc), do: {:ok, Enum.reverse(acc)}

  defp apply_action_list(<<omd::binary-size(4), rest::binary>>, count, state, acc) do
    case Data.decode(rest) do
      {:ok, param, next_rest} ->
        apply_action_list(next_rest, count - 1, state, [run_action(omd, param, state) | acc])

      {:error, _} ->
        :error
    end
  end

  defp apply_action_list(_, _, _, _), do: :error

  defp run_action(omd, param, state) do
    {dar, opt_data} =
      if is_function(state.action_handler, 2) do
        state.action_handler.(omd, param)
      else
        {0, nil}
      end

    opt_bin =
      case opt_data do
        nil ->
          <<0>>

        {:data, val} ->
          case Data.encode(val) do
            {:ok, bin} -> <<1, bin::binary>>
            _ -> <<0>>
          end
      end

    [omd, dar, opt_bin]
  end

  defp encode_record_reply({:dar, dar}) when dar in 0..255, do: <<0, dar>>

  defp encode_record_reply({:rows, rows}) when is_list(rows) do
    case encode_rows(rows, []) do
      {:ok, encoded_rows} -> [1, Data.encode_length(length(rows)), encoded_rows]
      :error -> <<0, 255>>
    end
  end

  defp encode_record_reply(_), do: <<0, 255>>

  defp encode_rows([], acc), do: {:ok, Enum.reverse(acc)}

  defp encode_rows([row | rest], acc) when is_list(row) do
    case encode_cells(row, []) do
      {:ok, cells} -> encode_rows(rest, [cells | acc])
      :error -> :error
    end
  end

  defp encode_rows(_, _), do: :error

  defp encode_cells([], acc), do: {:ok, Enum.reverse(acc)}

  defp encode_cells([cell | rest], acc) do
    case Data.encode(cell) do
      {:ok, bin} -> encode_cells(rest, [bin | acc])
      {:error, _} -> :error
    end
  end

  defp apply_write(_oad, _value, %{write_mode: :read_only} = state), do: {3, state}

  defp apply_write(oad, value, %{write_mode: :memory} = state) do
    {0, %{state | objects: Map.put(state.objects, oad, value)}}
  end

  defp apply_write(oad, value, %{write_mode: :callback, write_callback: cb} = state)
       when is_function(cb, 2) do
    case cb.(oad, value) do
      :ok -> {0, %{state | objects: Map.put(state.objects, oad, value)}}
      {:ok, stored} -> {0, %{state | objects: Map.put(state.objects, oad, stored)}}
      {:error, dar} when dar in 1..255 -> {dar, state}
      _ -> {255, state}
    end
  end

  defp apply_write(_oad, _value, state), do: {3, state}

  defp encode_lookup(objects, oad) do
    case Map.fetch(objects, oad) do
      {:ok, value} ->
        case Data.encode(value) do
          {:ok, encoded} -> <<1, encoded::binary>>
          {:error, _} -> <<0, 255>>
        end

      :error ->
        <<0, 4>>
    end
  end

  defp current_date_time do
    {{y, m, d}, {h, min, s}} = :calendar.universal_time()
    dow = rem(:calendar.day_of_the_week({y, m, d}), 7)
    <<y::16, m, d, dow, h, min, s, 0::16>>
  end
end
