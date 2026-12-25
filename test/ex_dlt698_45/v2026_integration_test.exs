defmodule ExDlt69845.V2026IntegrationTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.{Client, Connection, Frame, Server, Session, VirtualBus}
  alias ExDlt69845.Codec.JSON
  alias ExDlt69845.Frame.{Address, Fragment, Management}
  alias ExDlt69845.Transport.Virtual

  @addr %Address{server: <<0x12, 0x34, 0x56, 0x78, 0x90, 0x12>>}
  @oad1 <<0x20, 0x0F, 0x02, 0x00>>
  @oad2 <<0x20, 0x00, 0x02, 0x01>>
  @omd1 <<0x00, 0x10, 0x01, 0x00>>
  @rec_oad <<0x50, 0x04, 0x02, 0x00>>
  @tsa <<0x05, 1, 2, 3, 4, 5>>

  defmodule ScriptTransport do
    @behaviour ExDlt69845.Transport

    @impl true
    def open(agent, _), do: {:ok, agent}

    @impl true
    def write(agent, bytes) do
      Agent.get_and_update(agent, fn s ->
        {reply, rest} =
          case s.writes do
            [r | tail] -> {r, tail}
            [] -> {:ok, []}
          end

        {reply, %{s | writes: rest, sent: s.sent ++ [bytes]}}
      end)
    end

    @impl true
    def read(agent, _timeout) do
      Agent.get_and_update(agent, fn s ->
        case s.reads do
          [r | tail] -> {r, %{s | reads: tail}}
          [] -> {{:error, :timeout}, s}
        end
      end)
    end

    @impl true
    def close(_), do: :ok
  end

  defp start_script(opts) do
    {:ok, ag} =
      Agent.start_link(fn ->
        %{
          writes: Keyword.get(opts, :writes, []),
          reads: Keyword.get(opts, :reads, []),
          sent: []
        }
      end)

    ag
  end

  defp encode!(frame) do
    {:ok, wire} = ExDlt69845.encode_frame(frame)
    wire
  end

  test "Session and Server interoperate over TCP for 2026 QoS 1/2, Compact, JSON, TimeTag, and PubSub" do
    server =
      start_supervised!(
        {Server,
         address: @addr,
         objects: %{@oad1 => {:long_unsigned, 5000}},
         record_handler: fn @rec_oad, _rsd, _rcsd -> {:rows, [[{:unsigned, 42}]]} end,
         json_handler: fn
           %{"op" => "ping"} -> {:ok, %{"op" => "pong", "hz" => 50.0}}
           _ -> :noreply
         end}
      )

    port = Server.port(server)

    # 1. 2026 QoS 1 Session: Compact GET/SET, JSON request, TimeTag
    sess_q1 =
      start_supervised!(
        {Session,
         target: {{127, 0, 0, 1}, port}, address: @addr, client_options: [version: 2026, qos: 1]},
        id: :sess_q1
      )

    tt = %{sent_at: <<2026::16, 12, 25, 14, 0, 0>>, delay: {1, 30}}
    assert :ok = Session.set_time_tag(sess_q1, tt)
    assert {:error, :invalid_time_tag} = Session.set_time_tag(sess_q1, :bad)

    assert {:ok, {:data, {:long_unsigned, 5000}}} = Session.compact_get(sess_q1, @oad1)
    assert {:ok, {:dar, 0}} = Session.compact_set(sess_q1, @oad2, {:long_unsigned, 2200})

    assert {:ok, {:compact_set_list, [{:dar, 0}, {:dar, 0}]}} =
             Session.compact_set_list(sess_q1, [
               {@oad1, {:long_unsigned, 5001}},
               {@oad2, {:long_unsigned, 2201}}
             ])

    assert {:ok,
            {:compact_list, [{:data, {:long_unsigned, 5001}}, {:data, {:long_unsigned, 2201}}]}} =
             Session.compact_get_list(sess_q1, [@oad1, @oad2])

    assert {:ok, {:compact_record, {:rows, [[{:unsigned, 42}]]}}} =
             Session.compact_get_record(sess_q1, @rec_oad, {:selector9, 1}, [{:oad, @oad1}])

    assert {:ok, %{"op" => "pong", "hz" => 50.0}} =
             Session.json_request(sess_q1, %{"op" => "ping"})

    # Trigger json_handler :noreply branch cleanly
    assert {:error, :timeout} = Session.json_request(sess_q1, %{"op" => "ignored"}, 50)
    assert :ok = Session.reconnect(sess_q1)

    # 2. 2026 QoS 2 Session: full 3-step handshake against Server
    sess_q2 =
      start_supervised!(
        {Session,
         target: {{127, 0, 0, 1}, port}, address: @addr, client_options: [version: 2026, qos: 2]},
        id: :sess_q2
      )

    assert {:ok, {:data, {:long_unsigned, 5001}}} = Session.get(sess_q2, @oad1)

    # 3. 2026 F3 PubSub: subscriber + publisher + Server.publish
    sub =
      start_supervised!(
        {Session,
         target: {{127, 0, 0, 1}, port}, address: @addr, client_options: [version: 2026, qos: 1]},
        id: :sub_sess
      )

    pub =
      start_supervised!(
        {Session,
         target: {{127, 0, 0, 1}, port}, address: @addr, client_options: [version: 2026, qos: 2]},
        id: :pub_sess
      )

    assert :ok = Session.subscribe(sub, "meter/+/freq")
    assert :ok = Session.publish(pub, "meter/m1/freq", %{"hz" => 50.02}, encoding: :json)

    assert {:ok, %{topic: "meter/m1/freq", payload: %{"hz" => 50.02}, encoding: :json}} =
             Session.poll_publication(sub, 2_000)

    # Non-matching topic is not delivered; Server.publish delivers matching topic
    assert {:ok, 0} = Server.publish(server, "other/topic", <<1, 2>>)
    assert {:ok, 1} = Server.publish(server, "meter/m2/freq", <<0x13, 0x88>>)

    assert {:ok, %{topic: "meter/m2/freq", payload: <<0x13, 0x88>>, encoding: :axdr}} =
             Session.poll_publication(sub)

    # Server malformed compact payloads, no record_handler/json_handler, and QoS edge cases
    srv_plain = start_supervised!({Server, address: @addr}, id: :srv_plain)
    p_plain = Server.port(srv_plain)
    {:ok, raw} = Connection.open({{127, 0, 0, 1}, p_plain})

    for bad <- [
          <<0x45, 2, 1, 5, 1>>,
          <<0x45, 3, 2, @rec_oad::binary, 99>>,
          <<0x45, 3, 3, @rec_oad::binary, 0, 0, 0>>,
          <<0x46, 1, 4, @oad1::binary, 99>>,
          <<0x46, 2, 5, 1, @oad1::binary, 99>>,
          <<0x46, 2, 6, 1, 1, 2>>,
          <<0x49, 1, 7, 0>>
        ] do
      :ok =
        Connection.send_frame(raw, %Frame{
          version: 2026,
          control: 0x04,
          management: %Management{qos: 0, sequence: 1},
          address: @addr,
          payload: bad
        })

      assert {:ok, _resp, raw_next} = Connection.receive_frame(raw, 1_000)
      _ = raw_next
    end

    # Server duplicate QoS 2 + ignored QoS ACK + JSON without handler (:noreply)
    dup_q2 = %Frame{
      version: 2026,
      control: 0x04,
      management: %Management{qos: 2, sequence: 9},
      address: @addr,
      payload: <<0x05, 1, 1, @oad1::binary, 0>>
    }

    :ok = Connection.send_frame(raw, dup_q2)
    assert {:ok, %Frame{control: 0x05}, raw} = Connection.receive_frame(raw, 1_000)
    :ok = Connection.send_frame(raw, dup_q2)
    assert {:ok, %Frame{control: 0x05}, raw} = Connection.receive_frame(raw, 1_000)

    # Unknown QoS 1 ACK -> ignored by server
    :ok =
      Connection.send_frame(raw, %Frame{
        version: 2026,
        control: 0x05,
        management: %Management{qos: 1, sequence: 77},
        address: @addr
      })

    # JSON frame with no json_handler on srv_plain -> :noreply, verified via FIFO GET barrier
    {:ok, json_req} = JSON.build_frame(%{"a" => 1}, address: @addr)
    :ok = Connection.send_frame(raw, json_req)

    :ok =
      Connection.send_frame(raw, %Frame{
        version: 2026,
        control: 0x04,
        management: %Management{qos: 0, sequence: 10},
        address: @addr,
        payload: <<0x05, 1, 10, @oad1::binary, 0>>
      })

    assert {:ok, %Frame{payload: <<0x85, 1, 10, _::binary>>}, raw} =
             Connection.receive_frame(raw, 1_000)

    Connection.close(raw)
  end

  test "Client covers get_all_next, fragment retries, QoS retries, incoming QoS 1/2, and full Proxy" do
    # Option validation branches
    assert {:error, :invalid_option} = Client.open(:x, @addr, version: 2017, qos: 1)
    assert {:error, :invalid_option} = Client.open(:x, @addr, version: 2026, qos: 3)
    assert {:error, :invalid_option} = Client.open(:x, @addr, version: 2017, time_tag: :bad)
    assert {:error, :invalid_option} = Client.open(:x, @addr, fragment_retries: -1)
    assert {:error, :invalid_option} = Client.open(:x, @addr, qos_ack_timeout_ms: 0)

    # 1. get_all_next: normals merge, records merge, DAR, inconsistent blocks, max_blocks, invalid, error
    b1_norm =
      encode!(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x85, 5, 1, 0, 1::16, 1, 1, @oad1::binary, 1, 17, 10, 0, 0>>
      })

    b2_norm =
      encode!(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x85, 5, 2, 1, 2::16, 1, 1, @oad2::binary, 1, 17, 20, 0, 0>>
      })

    b3_dar =
      encode!(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x85, 5, 3, 1, 1::16, 0, 4, 0, 0>>
      })

    b4_norm =
      encode!(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x85, 5, 4, 0, 1::16, 1, 1, @oad1::binary, 1, 17, 1, 0, 0>>
      })

    b5_rec =
      encode!(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x85, 5, 5, 1, 2::16, 2, 1, @rec_oad::binary, 1, 0, @oad1::binary, 0, 4, 0, 0>>
      })

    b6_not_last =
      encode!(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x85, 5, 6, 0, 1::16, 1, 1, @oad1::binary, 1, 17, 1, 0, 0>>
      })

    ag_next =
      start_script(
        reads: [
          {:ok, b1_norm},
          {:ok, b2_norm},
          {:ok, b3_dar},
          {:ok, b4_norm},
          {:ok, b5_rec},
          {:ok, b6_not_last},
          {:error, :timeout}
        ]
      )

    {:ok, c_next} =
      Client.open(ag_next, @addr, transport: ScriptTransport, close_on_timeout: false)

    assert {:ok,
            {:normals, [{@oad1, {:data, {:unsigned, 10}}}, {@oad2, {:data, {:unsigned, 20}}}]},
            c_next} = Client.get_all_next(c_next)

    assert {:ok, {:dar, 4}, c_next} = Client.get_all_next(c_next)
    assert {:error, :inconsistent_next_blocks, c_next} = Client.get_all_next(c_next)
    assert {:error, :max_blocks_exceeded, c_next} = Client.get_all_next(c_next, max_blocks: 1)
    assert {:error, :timeout, c_next} = Client.get_all_next(c_next, [], 10)
    assert {:error, :invalid_request, c_next} = Client.get_all_next(c_next, max_blocks: 0)
    Client.close(c_next)

    # 2. Fragment send retries: first ACK times out, retry succeeds; also retry deadline exhausted
    ack0 =
      encode!(%Frame{
        version: 2017,
        control: 0xE3,
        address: @addr,
        fragment: %Fragment{type: :ack, sequence: 0}
      })

    ack1 =
      encode!(%Frame{
        version: 2017,
        control: 0xE3,
        address: @addr,
        fragment: %Fragment{type: :ack, sequence: 1}
      })

    resp_dar =
      encode!(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x85, 1, 1, @oad1::binary, 0, 3, 0, 0>>
      })

    ag_fr = start_script(reads: [{:error, :timeout}, {:ok, ack0}, {:ok, ack1}, {:ok, resp_dar}])

    {:ok, c_fr} =
      Client.open(ag_fr, @addr,
        transport: ScriptTransport,
        max_fragment_payload: 4,
        fragment_retries: 2,
        fragment_ack_timeout_ms: 50
      )

    assert {:ok, {:dar, 3}, c_fr} = Client.get(c_fr, @oad1, 500)
    Client.close(c_fr)

    # Fragment retry when overall deadline already elapsed (sleep 3ms > 1ms deadline)
    defmodule SlowTimeoutTransport do
      @behaviour ExDlt69845.Transport
      @impl true
      def open(x, _), do: {:ok, x}
      @impl true
      def write(_, _), do: :ok

      @impl true
      def read(_, _) do
        Process.sleep(3)
        {:error, :timeout}
      end

      @impl true
      def close(_), do: :ok
    end

    {:ok, c_fre} =
      Client.open(:ok, @addr,
        transport: SlowTimeoutTransport,
        max_fragment_payload: 4,
        fragment_retries: 2,
        fragment_ack_timeout_ms: 1
      )

    assert {:error, :timeout, _} = Client.get(c_fre, @oad1, 1)

    # 3. 2026 QoS send retries, deferred response before ACK, QoS 2 confirm write fail, incoming QoS 1/2 responses
    q1_resp =
      encode!(%Frame{
        version: 2026,
        control: 0x04,
        management: %Management{qos: 1, sequence: 5},
        address: @addr,
        payload: <<0x85, 1, 1, @oad1::binary, 0, 3, 0, 0>>
      })

    q1_ack =
      encode!(%Frame{
        version: 2026,
        control: 0x05,
        management: %Management{qos: 1, sequence: 0},
        address: @addr
      })

    # Deferred app response arrives BEFORE QoS ACK, plus initial timeout triggers retry!
    ag_q1 = start_script(reads: [{:error, :timeout}, {:ok, q1_resp}, {:ok, q1_ack}])

    {:ok, c_q1} =
      Client.open(ag_q1, @addr,
        version: 2026,
        qos: 1,
        qos_retries: 2,
        qos_ack_timeout_ms: 50,
        transport: ScriptTransport
      )

    assert {:ok, {:dar, 3}, _} = Client.get(c_q1, @oad1, 500)

    # QoS send error, ACK read error, ACK timeout exhaustion, QoS 2 confirm write fail
    ag_q_err1 = start_script(writes: [{:error, :ewrite}])

    {:ok, c_qe1} =
      Client.open(ag_q_err1, @addr, version: 2026, qos: 1, transport: ScriptTransport)

    assert {:error, :ewrite, _} = Client.get(c_qe1, @oad1)

    ag_q_err2 = start_script(reads: [{:error, :eread}])

    {:ok, c_qe2} =
      Client.open(ag_q_err2, @addr, version: 2026, qos: 1, transport: ScriptTransport)

    assert {:error, :eread, _} = Client.get(c_qe2, @oad1)

    ag_q_err3 = start_script(reads: List.duplicate({:ok, q1_resp}, 500))

    {:ok, c_qe3} =
      Client.open(ag_q_err3, @addr, version: 2026, qos: 1, transport: ScriptTransport)

    assert {:error, :timeout, _} = Client.get(c_qe3, @oad1, 1)

    q2_ack =
      encode!(%Frame{
        version: 2026,
        control: 0x05,
        management: %Management{qos: 2, sequence: 0},
        address: @addr
      })

    ag_q_err4 = start_script(writes: [:ok, {:error, :ecfm}], reads: [{:ok, q2_ack}])

    {:ok, c_qe4} =
      Client.open(ag_q_err4, @addr, version: 2026, qos: 2, transport: ScriptTransport)

    assert {:error, :ecfm, _} = Client.get(c_qe4, @oad1)

    # Incoming QoS 2 response (request -> hold+ack, duplicate -> ack, stray ack -> ignored, confirm -> deliver)
    q2_in =
      encode!(%Frame{
        version: 2026,
        control: 0x04,
        management: %Management{qos: 2, sequence: 7},
        address: @addr,
        payload: <<0x85, 1, 1, @oad1::binary, 0, 3, 0, 0>>
      })

    q2_in_cfm =
      encode!(%Frame{
        version: 2026,
        control: 0x06,
        management: %Management{qos: 2, sequence: 7},
        address: @addr
      })

    q1_stray_ack =
      encode!(%Frame{
        version: 2026,
        control: 0x05,
        management: %Management{qos: 1, sequence: 99},
        address: @addr
      })

    # Incoming 2026 F3 pubsub frame ignored by check_link_envelope fallback during Client.get
    v26_pub =
      encode!(%Frame{
        version: 2026,
        control: 0x07,
        management: %Management{qos: 0, sequence: 1},
        pubsub: {:publish, "ignored/topic"},
        payload: <<1>>
      })

    ag_q2_in =
      start_script(
        reads: [{:ok, v26_pub}, {:ok, q1_stray_ack}, {:ok, q2_in}, {:ok, q2_in}, {:ok, q2_in_cfm}]
      )

    {:ok, c_q2i} = Client.open(ag_q2_in, @addr, version: 2026, transport: ScriptTransport)
    assert {:ok, {:dar, 3}, _} = Client.get(c_q2i, @oad1)

    # Incoming QoS ACK send failures (delivery ACK fail & hold ACK fail)
    ag_q1_af = start_script(writes: [:ok, {:error, :eack1}], reads: [{:ok, q1_resp}])
    {:ok, c_q1af} = Client.open(ag_q1_af, @addr, version: 2026, transport: ScriptTransport)
    assert {:error, :eack1, _} = Client.get(c_q1af, @oad1)

    ag_q2_af = start_script(writes: [:ok, {:error, :eack2}], reads: [{:ok, q2_in}])
    {:ok, c_q2af} = Client.open(ag_q2_af, @addr, version: 2026, transport: ScriptTransport)
    assert {:error, :eack2, _} = Client.get(c_q2af, @oad1)

    # 4. PubSub & JSON edge paths in Client (2017 unsupported, invalid topic/json,
    # incoming QoS 1/2 pub/json, timeout/error)
    {:ok, c17} = Client.open(start_script([]), @addr, version: 2017, transport: ScriptTransport)
    assert {:error, :unsupported_version, _} = Client.publish(c17, "a/b", <<1>>)
    assert {:error, :unsupported_version, _} = Client.subscribe(c17, "a/+")
    assert {:error, :unsupported_version, _} = Client.receive_publication(c17)
    assert {:error, :unsupported_version, _} = Client.json_request(c17, %{"a" => 1})

    # PubSub incoming QoS 2, bad JSON payload, non-pub frame skipped, timeout, closed, send fail
    pub_q2 =
      encode!(%Frame{
        version: 2026,
        control: 0x44,
        management: %Management{qos: 2, sequence: 3},
        pubsub: {:publish, "t/1"},
        payload: ~s({"ok":true})
      })

    pub_q2_cfm =
      encode!(%Frame{
        version: 2026,
        control: 0x46,
        management: %Management{qos: 2, sequence: 3}
      })

    pub_bad_json =
      encode!(%Frame{
        version: 2026,
        control: 0x47,
        management: %Management{qos: 0, sequence: 4},
        pubsub: {:publish, "t/2"},
        payload: "{bad"
      })

    non_pub =
      encode!(%Frame{
        version: 2026,
        control: 0x07,
        management: %Management{qos: 0, sequence: 5},
        payload: <<1>>
      })

    ag_pub =
      start_script(
        reads: [
          {:ok, non_pub},
          {:ok, pub_q2},
          {:ok, pub_q2_cfm},
          {:ok, pub_bad_json},
          {:error, :timeout},
          {:error, :closed}
        ]
      )

    {:ok, c_pub} = Client.open(ag_pub, @addr, version: 2026, transport: ScriptTransport)
    assert {:error, :invalid_pubsub, c_pub} = Client.publish(c_pub, "bad/+", <<1>>)
    assert {:error, :invalid_pubsub, c_pub} = Client.subscribe(c_pub, "$bad")

    assert {:ok, %{topic: "t/1", payload: %{"ok" => true}, encoding: :json}, c_pub} =
             Client.receive_publication(c_pub, 500)

    assert {:error, :invalid_json, c_pub} = Client.receive_publication(c_pub, 500)
    assert {:error, :timeout, c_pub} = Client.receive_publication(c_pub, 50)
    assert {:error, :closed, _} = Client.receive_publication(c_pub, 50)

    # receive_publication deadline elapsed & QoS ACK failure & send_oneway_2026 error
    ag_pub_dl = start_script(reads: List.duplicate({:ok, non_pub}, 500))
    {:ok, c_pdl} = Client.open(ag_pub_dl, @addr, version: 2026, transport: ScriptTransport)
    assert {:error, :timeout, _} = Client.receive_publication(c_pdl, 1)

    ag_pub_af = start_script(writes: [{:error, :eio}], reads: [{:ok, pub_q2}])
    {:ok, c_paf} = Client.open(ag_pub_af, @addr, version: 2026, transport: ScriptTransport)
    assert {:error, :eio, _} = Client.receive_publication(c_paf, 500)

    ag_ow = start_script(writes: [{:error, :eio}])
    {:ok, c_ow} = Client.open(ag_ow, @addr, version: 2026, transport: ScriptTransport)
    assert {:error, :eio, _} = Client.publish(c_ow, "a/b", <<1>>)

    # JSON request edge cases: invalid_json, flush error, QoS 2 incoming response,
    # wrong addr skip, non-json skip, bad json payload, timeout, closed, deadline
    json_other_addr =
      encode!(%Frame{
        version: 2026,
        control: 0x47,
        management: %Management{qos: 0, sequence: 1},
        address: %{@addr | client: 9},
        payload: ~s({"x":1})
      })

    json_q2 =
      encode!(%Frame{
        version: 2026,
        control: 0x44,
        management: %Management{qos: 2, sequence: 2},
        address: @addr,
        payload: ~s({"ok":1})
      })

    json_q2_cfm =
      encode!(%Frame{
        version: 2026,
        control: 0x46,
        management: %Management{qos: 2, sequence: 2},
        address: @addr
      })

    json_bad =
      encode!(%Frame{
        version: 2026,
        control: 0x47,
        management: %Management{qos: 0, sequence: 3},
        address: @addr,
        payload: "not-json"
      })

    ag_j =
      start_script(
        reads: [
          {:ok, non_pub},
          {:ok, json_other_addr},
          {:ok, json_q2},
          {:ok, json_q2_cfm},
          {:ok, json_bad}
        ]
      )

    {:ok, c_j} = Client.open(ag_j, @addr, version: 2026, transport: ScriptTransport)
    assert {:error, :invalid_json, c_j} = Client.json_request(c_j, :bad_atom)
    assert {:ok, %{"ok" => 1}, c_j} = Client.json_request(c_j, %{"q" => 1})
    assert {:error, :invalid_json, _} = Client.json_request(c_j, %{"q" => 2})

    ag_j_err = start_script(writes: [{:error, :ewrite}])
    {:ok, c_je} = Client.open(ag_j_err, @addr, version: 2026, transport: ScriptTransport)
    assert {:error, :ewrite, _} = Client.json_request(c_je, %{"q" => 1})

    ag_j_af = start_script(writes: [:ok, {:error, :eio}], reads: [{:ok, json_q2}])
    {:ok, c_jaf} = Client.open(ag_j_af, @addr, version: 2026, transport: ScriptTransport)
    assert {:error, :eio, _} = Client.json_request(c_jaf, %{"q" => 1})

    ag_j_to = start_script(reads: [{:error, :timeout}])
    {:ok, c_jto} = Client.open(ag_j_to, @addr, version: 2026, transport: ScriptTransport)
    assert {:error, :timeout, _} = Client.json_request(c_jto, %{"q" => 1}, 50)

    ag_j_cl = start_script(reads: [{:error, :closed}])
    {:ok, c_jcl} = Client.open(ag_j_cl, @addr, version: 2026, transport: ScriptTransport)
    assert {:error, :closed, _} = Client.json_request(c_jcl, %{"q" => 1}, 50)

    ag_j_dl = start_script(reads: List.duplicate({:ok, non_pub}, 500))
    {:ok, c_jdl} = Client.open(ag_j_dl, @addr, version: 2026, transport: ScriptTransport)
    assert {:error, :timeout, _} = Client.json_request(c_jdl, %{"q" => 1}, 1)

    # Flush error in json_request via failing flush transport
    defmodule BadFlushTransport do
      @behaviour ExDlt69845.Transport
      @impl true
      def open(x, _), do: {:ok, x}
      @impl true
      def write(_, _), do: :ok
      @impl true
      def read(_, _), do: {:error, :timeout}
      @impl true
      def flush(_), do: {:error, :flush_bad}
      @impl true
      def close(_), do: :ok
    end

    {:ok, c_jfl} =
      Client.open(:ok, @addr,
        version: 2026,
        transport: BadFlushTransport,
        flush_before_request: true
      )

    assert {:error, :flush_bad, _} = Client.json_request(c_jfl, %{"q" => 1})

    # Compact & Proxy default-arity invalid_request branches on Client
    {:ok, c_cmp} = Client.open(start_script([]), @addr, version: 2026, transport: ScriptTransport)
    assert {:error, :invalid_request, c_cmp} = Client.compact_get(c_cmp, <<1>>)
    assert {:error, :invalid_request, c_cmp} = Client.compact_get_list(c_cmp, [])
    assert {:error, :invalid_request, c_cmp} = Client.compact_get_record(c_cmp, <<1>>, :none, [])
    assert {:error, :invalid_request, c_cmp} = Client.compact_set(c_cmp, <<1>>, nil)
    assert {:error, :invalid_request, c_cmp} = Client.compact_set_list(c_cmp, [])

    assert {:error, :invalid_request, c_cmp} =
             Client.proxy_get_record(c_cmp, 5, <<1>>, @oad1, :none, [])

    assert {:error, :invalid_request, c_cmp} = Client.proxy_set_list(c_cmp, 5, [])
    assert {:error, :invalid_request, c_cmp} = Client.proxy_set_then_get_list(c_cmp, 5, [])
    assert {:error, :invalid_request, c_cmp} = Client.proxy_action_list(c_cmp, 5, [])
    assert {:error, :invalid_request, c_cmp} = Client.proxy_action_then_get_list(c_cmp, 5, [])
    assert {:error, :invalid_request, _} = Client.proxy_inner_trans_command(c_cmp, [])

    # 5. Session wrappers for Proxy [2..6, 8], get_all_next, set_time_tag(:busy), oneway error
    {:ok, bus} =
      VirtualBus.start_link(name: :"proxy_all_bus_#{System.unique_integer([:positive])}")

    on_exit(fn -> if Process.alive?(bus), do: GenServer.stop(bus) end)
    parent = self()

    responder =
      Task.async(fn ->
        {:ok, conn} = Connection.open(bus, transport: Virtual)
        send(parent, :proxy_ready)

        replies = [
          <<0x89, 2, 1, 6, @tsa::binary, @rec_oad::binary, 1, 0, @oad1::binary, 0, 4, 0, 0>>,
          <<0x89, 3, 2, 1, 6, @tsa::binary, 1, @oad1::binary, 0, 0, 0>>,
          <<0x89, 4, 3, 1, 6, @tsa::binary, 1, @oad1::binary, 0, @oad2::binary, 1, 17, 1, 0, 0>>,
          <<0x89, 5, 4, 1, 6, @tsa::binary, 1, @omd1::binary, 0, 0, 0, 0>>,
          <<0x89, 6, 5, 1, 6, @tsa::binary, 1, @omd1::binary, 0, 0, @oad1::binary, 0, 4, 0, 0>>,
          <<0x89, 8, 6, 1, 1, 0, 0, 0, 0>>,
          <<0x85, 5, 7, 1, 1::16, 1, 1, @oad1::binary, 1, 17, 8, 0, 0>>
        ]

        conn =
          Enum.reduce(replies, conn, fn rep, conn ->
            {:ok, _, conn} = Connection.receive_frame(conn, 2_000)

            :ok =
              Connection.send_frame(conn, %Frame{
                version: 2017,
                control: 0xC3,
                address: @addr,
                payload: rep
              })

            conn
          end)

        Connection.close(conn)
      end)

    assert_receive :proxy_ready, 1_000

    sess =
      start_supervised!(
        {Session,
         target: bus,
         address: @addr,
         client_options: [transport: Virtual, flush_before_request: false]},
        id: :proxy_sess
      )

    assert {:ok, {:proxy_get_record, {@tsa, %{oad: @rec_oad}}}} =
             Session.proxy_get_record(sess, 10, @tsa, @rec_oad, {:selector9, 1}, [{:oad, @oad1}])

    assert {:ok, {:proxy_set_list, [{@tsa, [{@oad1, {:dar, 0}}]}]}} =
             Session.proxy_set_list(sess, 10, [%{tsa: @tsa, timeout: 5, items: [{@oad1, nil}]}])

    assert {:ok, {:proxy_set_then_get_list, _}} =
             Session.proxy_set_then_get_list(sess, 10, [
               %{tsa: @tsa, timeout: 5, items: [{@oad1, nil, @oad2, 0}]}
             ])

    assert {:ok, {:proxy_action_list, _}} =
             Session.proxy_action_list(sess, 10, [
               %{tsa: @tsa, timeout: 5, items: [{@omd1, nil}]}
             ])

    assert {:ok, {:proxy_action_then_get_list, _}} =
             Session.proxy_action_then_get_list(sess, 10, [
               %{tsa: @tsa, timeout: 5, items: [{@omd1, nil, @oad1, 0}]}
             ])

    assert {:ok, {:proxy_inner_trans, [{1, {:dar, 0}}]}} =
             Session.proxy_inner_trans_command(sess, [
               %{logical_address: 1, frame_timeout_s: 5, byte_timeout_ms: 100, command: <<1>>}
             ])

    assert {:ok, {:normals, [{@oad1, {:data, {:unsigned, 8}}}]}} = Session.get_all_next(sess)
    Task.await(responder)

    # Session oneway error (publish on 2017 session) + set_time_tag(:busy)
    assert {:error, :unsupported_version} = Session.publish(sess, "a/b", <<1>>)

    act_sess =
      start_supervised!(
        {Session,
         target: bus, address: @addr, active: true, client_options: [transport: Virtual]},
        id: :act_tt_sess
      )

    assert :ok = Session.get(act_sess, @oad1, 150)
    assert {:error, :busy} = Session.set_time_tag(act_sess, nil)
    assert_receive {:ex_dlt698_45, %{op: :get}, {:error, :timeout}}, 1_000
  end
end
