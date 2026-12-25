defmodule ExDlt69845.CoverageCompletionTest do
  use ExUnit.Case, async: true
  import ExUnit.CaptureIO

  alias ExDlt69845.APDU
  alias ExDlt69845.APDU.{Action, Connect, Data, Get, Link, Proxy, Release, Report, Security, Set}

  alias ExDlt69845.{
    Client,
    Connection,
    Frame,
    ObjectId,
    Query,
    Server,
    Session,
    Telemetry,
    VirtualBus
  }

  alias ExDlt69845.Frame.{Address, Fragment, Management}
  alias ExDlt69845.Link.{Fragmenter, QoS}
  alias ExDlt69845.Transport.{Serial, TCP, Virtual}
  alias Mix.Tasks.Dlt698

  @addr %Address{server: <<0x12, 0x34, 0x56, 0x78, 0x90, 0x12>>}
  @oad1 <<0x20, 0x0F, 0x02, 0x00>>
  @oad2 <<0x20, 0x00, 0x02, 0x01>>
  @omd1 <<0x00, 0x10, 0x01, 0x00>>
  @rec_oad <<0x50, 0x04, 0x02, 0x00>>
  @port_oad <<0xF2, 0x01, 0x02, 0x01>>

  defmodule PassSecurity do
    @behaviour ExDlt69845.SecurityProvider

    @impl true
    def protect(apdu, _opts),
      do: {:ok, %{body: {:plaintext, apdu}, auth: {:rn, <<1, 2, 3, 4>>}}}

    @impl true
    def unprotect(%{body: {:plaintext, apdu}}, _opts), do: {:ok, apdu}
    def unprotect(_, _opts), do: {:error, :bad_security}
  end

  test "Mix.Tasks.Dlt698, Query, and top-level ExDlt69845 cover CLI and frame diagnostics" do
    assert {:ok, info} = ExDlt69845.info("200F0200")
    assert info.name == "电网频率"
    assert Enum.any?(ExDlt69845.search("频率"), &(&1.oad == @oad1))

    assert {:error, :invalid_option} =
             Query.pack_get_request("123456789012", "200F", version: 2020)

    assert {:error, :invalid_option} =
             Query.pack_get_request("123456789012", "200F", preamble_count: -1)

    sample_hex = "6817004305259448042324000EFC05010100000200005FDA16"

    assert capture_io(fn -> Dlt698.run(["-h"]) end) =~ "用法: mix dlt698"
    assert capture_io(fn -> Dlt698.run([]) end) =~ "用法: mix dlt698"
    assert capture_io(fn -> Dlt698.run(["-i", "200F0200"]) end) =~ "电网频率"
    assert capture_io(fn -> Dlt698.run(["-i", "FFFFFFFF"]) end) =~ "未找到标准对象标识"
    assert capture_io(fn -> Dlt698.run(["-s", "电压"]) end) =~ "0x20000200"

    assert capture_io(fn -> Dlt698.run(["-p", "200F0200", "-v", "2026"]) end) =~
             "生成 2026 测试 GET 报文"

    assert capture_io(:stderr, fn ->
             capture_io(fn -> Dlt698.run(["-p", "200F0200", "-v", "9999"]) end)
           end) =~ "打包失败"

    assert capture_io(fn -> Dlt698.run(["-u", sample_hex]) end) =~ "GET-RequestNormal"
    assert capture_io(fn -> Dlt698.run([sample_hex]) end) =~ "协议版本 : 2017"

    # Exercise every APDU summary branch in Query.inspect_frame/1
    payloads = [
      <<0x01, 0>>,
      <<0x81, 0>>,
      <<0x02, 0>>,
      <<0x82, 0>>,
      <<0x03, 1>>,
      <<0x83, 1>>,
      <<0x84, 2>>,
      <<0x05, 1, 1, @oad1::binary, 0>>,
      <<0x85, 1, 1, 0xFF, 0xFF, 0x02, 0x00, 0, 4, 0, 0>>,
      <<0x05, 2, 1, 0>>,
      <<0x85, 2, 1, 0>>,
      <<0x05, 3, 1, @rec_oad::binary>>,
      <<0x85, 3, 1, @rec_oad::binary>>,
      <<0x06, 1, 1>>,
      <<0x86, 1, 1>>,
      <<0x07, 1, 1>>,
      <<0x87, 1, 1>>,
      <<0x08, 1, 1>>,
      <<0x88, 1, 1>>,
      <<0x09, 1, 1>>,
      <<0x89, 1, 1>>,
      <<0x10, 0>>,
      <<0x90, 0>>,
      <<0xEE, 1, 2>>,
      <<>>,
      <<0xAB, 0xCD>>
    ]

    capture_io(fn ->
      for p <- payloads do
        {:ok, wire} =
          ExDlt69845.encode_frame(%Frame{
            version: 2017,
            control: 0x43,
            address: @addr,
            payload: p
          })

        assert {:ok, _} = ExDlt69845.inspect_frame(wire)
      end

      # 2026 frame without address option & invalid input
      {:ok, no_addr} =
        ExDlt69845.encode_frame(%Frame{
          version: 2026,
          control: 0x44,
          management: %Management{},
          payload: "{}"
        })

      assert {:ok, _} = Query.inspect_frame(no_addr)
      assert {:error, _} = Query.inspect_frame("not-a-frame")
    end)
  end

  test "VirtualBus telemetry, default name, dead peer cleanup, and error paths" do
    assert VirtualBus.default_name() == ExDlt69845.VirtualBus.Default
    bus_name = :"vbus_tel_#{System.unique_integer([:positive])}"
    {:ok, bus} = VirtualBus.start_link(name: bus_name, telemetry: true)
    on_exit(fn -> if Process.alive?(bus), do: GenServer.stop(bus) end)

    id = make_ref()
    event = [:ex_dlt698_45, :virtual_bus, :broadcast]
    :telemetry.attach(id, event, &__MODULE__.collect_bus/4, {self(), bus})
    on_exit(fn -> :telemetry.detach(id) end)

    assert {:ok, ^bus} = VirtualBus.get_or_start(bus_name)
    assert {:ok, ^bus} = VirtualBus.get_or_start(bus)

    ephemeral =
      spawn(fn ->
        receive do
          :stop -> :ok
        end
      end)

    assert :ok = VirtualBus.attach(bus_name, ephemeral)
    assert :ok = VirtualBus.attach(bus_name, ephemeral)
    assert :ok = VirtualBus.attach(bus_name, self())

    VirtualBus.broadcast(bus_name, self(), <<1, 2, 3>>)
    assert_receive {^event, %{count: 1, bytes: 3, recipients: 1, endpoints: 2}, %{bus_pid: ^bus}}

    send(ephemeral, :stop)
    Process.sleep(15)
    assert VirtualBus.peers(bus_name) == [self()]
    assert :ok = VirtualBus.detach(bus_name, self())
    assert :ok = VirtualBus.detach(bus_name, self())

    assert {:error, :dead} = VirtualBus.attach(ephemeral, self())
    assert :ok = VirtualBus.detach(ephemeral, self())
    assert VirtualBus.peers(:nonexistent_bus_name) == []
    assert :ok = VirtualBus.detach(:nonexistent_bus_name, self())
    assert :ok = VirtualBus.broadcast(:nonexistent_bus_name, self(), <<1>>)
  end

  test "APDU.Connect auth branches, Fragmenter guards, QoS edge cases, and ObjectId helpers" do
    # Connect auth mechanisms and auth_info decoding
    assert {:ok, _} = Connect.encode_request(1, security: {:password, "secret"})
    assert {:ok, _} = Connect.encode_request(1, security: {:symmetry, <<1, 2>>, <<3, 4>>})
    assert {:ok, _} = Connect.encode_request(1, security: {:signature, <<1>>, <<2>>})
    assert {:error, :invalid_connect_request} = Connect.encode_request(1, security: :bad)
    assert {:error, :invalid_connect_request} = Connect.encode_request(99, [])
    assert {:error, :invalid_connect_request} = Connect.encode_request(1, version: -1)

    factory = <<"TOPS01021607310102160731", 0::64>>
    confs = :binary.copy(<<0xFF>>, 24)
    # auth_info present (1), rn=<<0xAA,0xBB>>, sig=<<0xCC>>
    resp_with_auth =
      <<0x82, 1, factory::binary, 0x0010::16, confs::binary, 1024::16, 1024::16, 1, 1024::16,
        100::32, 0, 1, 2, 0xAA, 0xBB, 1, 0xCC, 0, 0>>

    assert {:ok, {1, %{auth_info: %{rn: <<0xAA, 0xBB>>, signature: <<0xCC>>}}, _}} =
             Connect.decode_response(resp_with_auth)

    assert {:error, :invalid_connect_response} = Connect.decode_response(<<0x82, 1, 0>>)
    assert {:ok, {:remote_error, 2}, _} = Connect.response(<<0xEE, 1, 2, 0, 0>>, 1)

    # Fragmenter edge cases
    assert {:error, :invalid_frame} =
             Fragmenter.split(
               %Frame{version: 2026, control: 4, management: nil, payload: <<1, 2, 3>>},
               2
             )

    assert {:error, :invalid_fragment} =
             Fragmenter.ack_frame(%Frame{version: 2026, control: 4, management: nil}, 0)

    small = %Frame{version: 2017, control: 0x43, address: @addr, payload: <<1, 2>>}
    assert {:ok, [^small]} = Fragmenter.split(small, 10)
    assert {:complete, ^small, _} = Fragmenter.feed(Fragmenter.new(), small)

    assert {:error, :invalid_sequence} = Fragmenter.split(small, 1, start_sequence: 5000)
    assert_raise ArgumentError, fn -> Fragmenter.new(max_fragments: 1) end

    {:ok, [f1, _f2]} = Fragmenter.split(small, 1)
    {:continue, 0, st} = Fragmenter.feed(Fragmenter.new(), f1)
    assert {:error, :unexpected_unfragmented_frame, _} = Fragmenter.feed(st, small)

    # QoS edge cases
    q0 = %Frame{version: 2026, control: 4, management: %Management{qos: 0}}
    assert {:done, ^q0, s} = QoS.track_outgoing(QoS.new(), q0)
    assert {:deliver, ^q0, nil, _} = QoS.handle_incoming(s, q0)
    assert {:error, :invalid_qos_frame} = QoS.track_outgoing(s, small)
    assert {:ignored, _} = QoS.handle_incoming(s, small)

    # ObjectId helpers
    assert length(ObjectId.all()) > 20
    assert {:ok, @oad1} = ObjectId.normalize_oad(0x200F0200)
    assert {:error, :invalid_oad} = ObjectId.normalize_oad(:bad)

    # Link/Release/Set/Action/Proxy/Report/Security error branches
    assert {:error, :invalid_link_request} = Link.encode_request(99, :login, 60, <<0::80>>)
    assert {:error, :invalid_link_response} = Link.encode_response(99, %{})
    assert {:error, :invalid_release_request} = Release.encode_request(99)
    assert {:error, :invalid_release_notification} = Release.decode_notification(<<0x84>>)
    assert {:error, :invalid_set_request} = Set.encode_request(99, @oad1, nil)
    assert {:error, :invalid_set_request} = Set.encode_then_get_request(1, [])
    assert {:error, :invalid_action_request} = Action.encode_request(99, @omd1, nil)
    assert {:error, :invalid_action_request} = Action.encode_then_get_request(1, [])
    assert {:error, :invalid_proxy_request} = Proxy.encode_get_list_request(1, 10, [])

    assert {:error, :invalid_proxy_request} =
             Proxy.encode_trans_command_request(1, <<1>>, {6, 2, 8, 1, 0}, 5, 100, <<>>)

    assert {:error, :invalid_proxy_request} =
             Proxy.encode_trans_command_request(1, @port_oad, :bad, 5, 100, <<>>)

    assert {:error, :invalid_report_response} = Report.encode_response_list(99, [])
    assert {:error, :invalid_report_response} = Report.encode_response_record_list(99, [])
    assert {:error, :invalid_report_response} = Report.encode_response_trans_data(99)
    assert {:error, :invalid_security_request} = Security.encode_request(%{})
    assert {:error, :invalid_security_response} = Security.encode_response(%{})
  end

  test "Client covers fragmented send with last ACK, security DAR, ThenGet, and Proxy" do
    {:ok, bus} =
      VirtualBus.start_link(name: :"client_cov_bus_#{System.unique_integer([:positive])}")

    on_exit(fn -> if Process.alive?(bus), do: GenServer.stop(bus) end)
    parent = self()

    responder =
      Task.async(fn ->
        {:ok, conn} = Connection.open(bus, transport: Virtual)
        send(parent, :ready)

        # 1. Receive 3-fragment GET request (max_fragment_payload: 4 -> 8-byte GET splits into 2)
        {:ok, %Frame{fragment: %Fragment{type: :first, sequence: 0}}, conn} =
          Connection.receive_frame(conn, 2_000)

        :ok =
          Connection.send_frame(conn, %Frame{
            version: 2017,
            control: 0xE3,
            address: @addr,
            fragment: %Fragment{type: :ack, sequence: 0}
          })

        {:ok, %Frame{fragment: %Fragment{type: :last, sequence: 1}}, conn} =
          Connection.receive_frame(conn, 2_000)

        :ok =
          Connection.send_frame(conn, %Frame{
            version: 2017,
            control: 0xE3,
            address: @addr,
            fragment: %Fragment{type: :ack, sequence: 1}
          })

        :ok =
          Connection.send_frame(conn, %Frame{
            version: 2017,
            control: 0xC3,
            address: @addr,
            payload: <<0x85, 1, 1, @oad1::binary, 1, 17, 7, 0, 0>>
          })

        # 2. set_then_get (piid=2)
        {:ok, _, conn} = Connection.receive_frame(conn, 2_000)

        :ok =
          Connection.send_frame(conn, %Frame{
            version: 2017,
            control: 0xC3,
            address: @addr,
            payload: <<0x86, 3, 2, 1, @oad1::binary, 0, @oad2::binary, 1, 17, 8, 0, 0>>
          })

        # 3. action_then_get (piid=3)
        {:ok, _, conn} = Connection.receive_frame(conn, 2_000)

        :ok =
          Connection.send_frame(conn, %Frame{
            version: 2017,
            control: 0xC3,
            address: @addr,
            payload: <<0x87, 3, 3, 1, @omd1::binary, 0, 0, @oad2::binary, 1, 17, 9, 0, 0>>
          })

        # 4. proxy_get_list (piid=4)
        {:ok, _, conn} = Connection.receive_frame(conn, 2_000)
        tsa = <<0x05, 1, 2, 3, 4, 5>>

        :ok =
          Connection.send_frame(conn, %Frame{
            version: 2017,
            control: 0xC3,
            address: @addr,
            payload: <<0x89, 1, 4, 1, 6, tsa::binary, 1, @oad1::binary, 1, 17, 10, 0, 0>>
          })

        # 5. proxy_trans_command (piid=5)
        {:ok, _, conn} = Connection.receive_frame(conn, 2_000)

        :ok =
          Connection.send_frame(conn, %Frame{
            version: 2017,
            control: 0xC3,
            address: @addr,
            payload: <<0x89, 7, 5, @port_oad::binary, 1, 2, 0xAA, 0xBB, 0, 0>>
          })

        # 6. get_record_list (piid=6)
        {:ok, _, conn} = Connection.receive_frame(conn, 2_000)

        :ok =
          Connection.send_frame(conn, %Frame{
            version: 2017,
            control: 0xC3,
            address: @addr,
            payload: <<0x85, 4, 6, 1, @rec_oad::binary, 1, 0, @oad1::binary, 0, 4, 0, 0>>
          })

        Connection.close(conn)
      end)

    assert_receive :ready, 1_000

    {:ok, client} =
      Client.open(bus, @addr,
        transport: Virtual,
        max_fragment_payload: 4,
        flush_before_request: false
      )

    assert {:ok, {:data, {:unsigned, 7}}, client} = Client.get(client, @oad1, 2_000)
    client = %{client | max_fragment_payload: nil}

    assert {:ok, {:then_get_list, [{@oad1, {:dar, 0}, @oad2, {:data, {:unsigned, 8}}}]}, client} =
             Client.set_then_get(client, [{@oad1, {:unsigned, 1}, @oad2, 0}], 2_000)

    assert {:ok, {:then_get_list, [{@omd1, {:action, 0, nil}, @oad2, {:data, {:unsigned, 9}}}]},
            client} =
             Client.action_then_get(client, [{@omd1, nil, @oad2, 0}], 2_000)

    tsa = <<0x05, 1, 2, 3, 4, 5>>

    assert {:ok, {:proxy_get_list, [{^tsa, [{@oad1, {:data, {:unsigned, 10}}}]}]}, client} =
             Client.proxy_get_list(client, 10, [%{tsa: tsa, timeout: 5, oads: [@oad1]}], 2_000)

    assert {:ok, {:trans_data, <<0xAA, 0xBB>>}, client} =
             Client.proxy_trans_command(
               client,
               @port_oad,
               {6, 2, 8, 1, 0},
               5,
               100,
               <<1, 2>>,
               2_000
             )

    assert {:ok, {:record_list, [%{oad: @rec_oad, result: {:dar, 4}}]}, client} =
             Client.get_record_list(client, [{@rec_oad, {:selector9, 1}, [{:oad, @oad1}]}], 2_000)

    Task.await(responder)
    Client.close(client)
  end

  test "Client handles SECURITY-Response DAR error and Server callback write mode + broadcast silence" do
    {:ok, bus} = VirtualBus.start_link(name: :"sec_dar_bus_#{System.unique_integer([:positive])}")
    on_exit(fn -> if Process.alive?(bus), do: GenServer.stop(bus) end)
    parent = self()

    responder =
      Task.async(fn ->
        {:ok, conn} = Connection.open(bus, transport: Virtual)
        send(parent, :sec_ready)
        {:ok, _, conn} = Connection.receive_frame(conn, 2_000)
        {:ok, dar_sec} = Security.encode_response(%{body: {:dar, 22}, mac: nil})

        :ok =
          Connection.send_frame(conn, %Frame{
            version: 2017,
            control: 0xC3,
            address: @addr,
            payload: dar_sec
          })

        Connection.close(conn)
      end)

    assert_receive :sec_ready, 1_000

    {:ok, client} =
      Client.open(bus, @addr,
        transport: Virtual,
        security_provider: PassSecurity,
        flush_before_request: false
      )

    assert {:error, {:security_dar, 22}, client} = Client.get(client, @oad1, 2_000)
    Task.await(responder)
    Client.close(client)

    # Server callback write mode + broadcast request
    {:ok, server} =
      Server.start_link(
        address: @addr,
        write_mode: :callback,
        write_callback: fn
          @oad1, {:long_unsigned, v} when v > 0 -> {:ok, {:long_unsigned, v + 1}}
          _, _ -> {:error, 8}
        end
      )

    on_exit(fn -> if Process.alive?(server), do: Server.stop(server) end)
    port = Server.port(server)
    {:ok, tcp_client} = Client.open({{127, 0, 0, 1}, port}, @addr)
    assert {:ok, {:dar, 0}, tcp_client} = Client.set(tcp_client, @oad1, {:long_unsigned, 100})
    assert {:ok, {:long_unsigned, 101}} = Server.get_object(server, @oad1)
    assert {:ok, {:dar, 8}, tcp_client} = Client.set(tcp_client, @oad2, {:unsigned, 0})
    Client.close(tcp_client)

    # Broadcast frame mutates state silently without sending a reply
    {:ok, conn} = Connection.open({{127, 0, 0, 1}, port})

    {:ok, set_apdu} = Set.encode_request(1, @oad1, {:long_unsigned, 200})

    :ok =
      Connection.send_frame(conn, %Frame{
        version: 2017,
        control: 0x43,
        address: %Address{type: :broadcast, server: <<0xAA>>},
        payload: set_apdu
      })

    assert {:error, :timeout, conn} = Connection.receive_frame(conn, 50)
    assert {:ok, {:long_unsigned, 201}} = Server.get_object(server, @oad1)
    Connection.close(conn)
  end

  test "Session covers poll_report auto-ACK (all 3 report types), heartbeats, and all forwarding wrappers" do
    {:ok, bus} =
      VirtualBus.start_link(name: :"sess_cov_bus_#{System.unique_integer([:positive])}")

    on_exit(fn -> if Process.alive?(bus), do: GenServer.stop(bus) end)
    parent = self()

    {:ok, session} =
      Session.start_link(
        target: bus,
        address: @addr,
        heartbeat_interval_ms: 40,
        on_report: fn notif, _meta -> send(parent, {:got_report, notif}) end,
        client_options: [transport: Virtual, version: 2026, flush_before_request: false]
      )

    on_exit(fn -> if Process.alive?(session), do: Session.close(session) end)

    {:ok, peer} = Connection.open(bus, transport: Virtual)

    # 1. Verify periodic heartbeat fires and gets a response
    {:ok, %Frame{payload: <<0x01, hb_piid, 1, _::binary>>}, peer} =
      Connection.receive_frame(peer, 1_000)

    {:ok, hb_resp} =
      Link.encode_response(hb_piid, %{
        clock_trusted?: true,
        result: 0,
        request_time: <<0::80>>,
        received_time: <<0::80>>,
        response_time: <<0::80>>
      })

    :ok =
      Connection.send_frame(peer, %Frame{
        version: 2026,
        control: 0x07,
        management: %Management{qos: 0, sequence: 0},
        address: @addr,
        payload: hb_resp
      })

    # 2. Push all 3 report notification types and verify poll_report + auto-ACK
    reports = [
      <<0x88, 1, 1, 1, @oad1::binary, 1, 17, 5, 0, 0>>,
      <<0x88, 2, 2, 1, @rec_oad::binary, 1, 0, @oad1::binary, 1, 1, 17, 6, 0, 0>>,
      <<0x88, 3, 3, @port_oad::binary, 1, 2, 0xAA, 0xBB, 0, 0>>
    ]

    for {rep_payload, expected_sub} <- Enum.zip(reports, [1, 2, 3]) do
      :ok =
        Connection.send_frame(peer, %Frame{
          version: 2026,
          control: 0x07,
          management: %Management{qos: 0, sequence: expected_sub},
          address: @addr,
          payload: rep_payload
        })

      assert {:ok, _notif, _meta} = Session.poll_report(session, 1_000)
      assert_receive {:got_report, _}, 500

      assert {:ok, %Frame{payload: <<0x08, ^expected_sub, _::binary>>}, peer_next} =
               Connection.receive_frame(peer, 1_000)

      _ = peer_next
    end

    assert Session.last_response(session) == %{follow_report: nil, time_tag: nil}
    Connection.close(peer)

    # 3. Verify Session forwarding wrappers against a live TCP Server
    {:ok, server} =
      Server.start_link(
        address: @addr,
        objects: %{@oad1 => {:long_unsigned, 5000}},
        record_handler: fn @rec_oad, _rsd, _rcsd -> {:rows, [[{:unsigned, 1}]]} end
      )

    on_exit(fn -> if Process.alive?(server), do: Server.stop(server) end)
    port = Server.port(server)

    {:ok, tcp_sess} = Session.start_link(target: {{127, 0, 0, 1}, port}, address: @addr)
    on_exit(fn -> if Process.alive?(tcp_sess), do: Session.close(tcp_sess) end)

    assert {:ok, {:scaled, 50.0, _}} = Session.get_scaled(tcp_sess, "200F0200")

    assert {:ok, {:record, _}} =
             Session.get_record(tcp_sess, @rec_oad, {:selector9, 1}, [{:oad, @oad1}])

    assert {:ok, {:list, _}} = Session.set_list(tcp_sess, [{@oad1, {:long_unsigned, 5001}}])
    assert {:ok, {:list, _}} = Session.action_list(tcp_sess, [{@omd1, {:integer, 0}}])
    # Unsupported by simple Server -> returns {:error, {:remote_error, 2}} cleanly
    assert {:error, {:remote_error, 2}} =
             Session.get_record_list(tcp_sess, [{@rec_oad, {:selector9, 1}, [{:oad, @oad1}]}])

    assert {:error, {:remote_error, 2}} = Session.get_next(tcp_sess, 1)
    assert {:error, {:remote_error, 2}} = Session.get_md5(tcp_sess, @oad1)

    assert {:error, {:remote_error, 2}} =
             Session.set_then_get(tcp_sess, [{@oad1, {:long_unsigned, 1}, @oad1, 0}])

    assert {:error, {:remote_error, 2}} =
             Session.action_then_get(tcp_sess, [{@omd1, nil, @oad1, 0}])

    assert {:error, {:remote_error, 2}} =
             Session.proxy_get_list(tcp_sess, 10, [%{tsa: <<5, 1, 2>>, timeout: 5, oads: [@oad1]}])

    assert {:error, {:remote_error, 2}} =
             Session.proxy_trans_command(tcp_sess, @port_oad, {6, 2, 8, 1, 0}, 5, 100, <<1>>)

    # 4. Active Session periodic heartbeat + busy poll_report + open failure
    {:ok, active_bus} =
      VirtualBus.start_link(name: :"act_hb_#{System.unique_integer([:positive])}")

    on_exit(fn -> if Process.alive?(active_bus), do: GenServer.stop(active_bus) end)

    {:ok, active_sess} =
      Session.start_link(
        target: active_bus,
        address: @addr,
        active: true,
        heartbeat_interval_ms: 25,
        client_options: [transport: Virtual]
      )

    on_exit(fn -> if Process.alive?(active_sess), do: Session.close(active_sess) end)
    assert :ok = Session.get(active_sess, @oad1, 120)
    assert {:error, :busy} = Session.poll_report(active_sess, 50)
    assert_receive {:ex_dlt698_45, %{op: :get}, {:error, :timeout}}, 1_000

    # Let active heartbeat fire in its background worker; Session stays responsive and reports :busy
    Process.sleep(40)
    assert {:error, :busy} = Session.poll_report(active_sess, 20)

    # Without heartbeat, poll_report times out cleanly
    {:ok, idle_sess} =
      Session.start_link(target: active_bus, address: @addr, client_options: [transport: Virtual])

    on_exit(fn -> if Process.alive?(idle_sess), do: Session.close(idle_sess) end)
    assert {:error, :timeout} = Session.poll_report(idle_sess, 20)

    Process.flag(:trap_exit, true)

    ExUnit.CaptureLog.capture_log(fn ->
      assert {:error, :invalid_address} = Session.start_link(target: active_bus, address: :bad)
    end)
  end

  test "covers remaining Client, APDU, Serial, and Server edge branches for >90% coverage" do
    # Client invalid_request branches
    {:ok, bus} = VirtualBus.start_link(name: :"edge_bus_#{System.unique_integer([:positive])}")
    on_exit(fn -> if Process.alive?(bus), do: GenServer.stop(bus) end)
    {:ok, client} = Client.open(bus, @addr, transport: Virtual)

    assert {:error, :invalid_request, client} = Client.get(client, <<1>>, 100)
    assert {:error, :invalid_request, client} = Client.get(client, @oad1, 0)
    assert {:error, :invalid_request, client} = Client.get_scaled(client, :bad)
    assert {:error, :invalid_request, client} = Client.get_list(client, [])
    assert {:error, :invalid_request, client} = Client.get_record(client, <<1>>, :none, [])
    assert {:error, :invalid_request, client} = Client.get_record_list(client, [])
    assert {:error, :invalid_request, client} = Client.get_next(client, -1)
    assert {:error, :invalid_request, client} = Client.get_md5(client, <<1>>)
    assert {:error, :invalid_request, client} = Client.set(client, <<1>>, nil)
    assert {:error, :invalid_request, client} = Client.set_then_get(client, [])
    assert {:error, :invalid_request, client} = Client.action(client, <<1>>, nil)
    assert {:error, :invalid_request, client} = Client.action_then_get(client, [])
    assert {:error, :invalid_request, client} = Client.proxy_get_list(client, 10, [])

    assert {:error, :invalid_request, client} =
             Client.proxy_trans_command(client, <<1>>, {6, 2, 8, 1, 0}, 5, 100, <<>>)

    assert {:error, :invalid_request, client} = Client.connect(client, version: -1)
    assert {:error, :invalid_request, client} = Client.link_request(client, :bad, 10, <<0::80>>)
    assert {:error, :unsupported_version} = Client.open(bus, @addr, version: 2020)
    assert {:error, :invalid_address} = Client.open(bus, :not_addr)

    # Non-numeric get_scaled error
    {:ok, peer} = Connection.open(bus, transport: Virtual)
    task = Task.async(fn -> Client.get_scaled(client, @oad1, [], 1_000) end)
    {:ok, _, peer} = Connection.receive_frame(peer, 1_000)

    :ok =
      Connection.send_frame(peer, %Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x85, 1, 1, @oad1::binary, 1, 9, 2, 1, 2, 0, 0>>
      })

    assert {:error, :non_numeric_data, client} = Task.await(task)
    Connection.close(peer)
    Client.close(client)

    # Serial flush & hook error & inter_frame_delay_ms
    {:ok, serial} =
      Serial.open(bus,
        driver: Virtual,
        inter_frame_delay_ms: 1,
        before_write: fn _ -> :ok end,
        after_write: fn _ -> {:error, :tx_drain_failed} end
      )

    assert :ok = Serial.flush(serial)
    assert {:error, :tx_drain_failed} = Serial.write(serial, <<1, 2>>)
    assert :ok = Serial.close(serial)

    # APDU Set / Action / Get error & unmatched paths
    assert :unmatched = Set.response(<<0x86, 2, 1, 1, @oad2::binary, 0, 0, 0>>, 1, [@oad1])
    assert {:error, :invalid_set_response} = Set.response(<<0x86, 2, 1, 1, 0>>, 1, [@oad1])

    assert :unmatched =
             Set.then_get_response(
               <<0x86, 3, 1, 1, @oad2::binary, 0, @oad1::binary, 0, 0, 0, 0>>,
               1,
               [{@oad1, @oad2}]
             )

    assert {:error, :invalid_set_response} =
             Set.then_get_response(<<0x86, 3, 1, 1, 0>>, 1, [{@oad1, @oad2}])

    assert {:ok, {:remote_error, 2}, _} =
             Set.then_get_response(<<0xEE, 1, 2, 0, 0>>, 1, [{@oad1, @oad2}])

    assert :unmatched = Action.response(<<0x87, 2, 1, 1, @oad2::binary, 0, 0, 0, 0>>, 1, [@omd1])
    assert {:error, :invalid_action_response} = Action.response(<<0x87, 2, 1, 1, 0>>, 1, [@omd1])

    assert :unmatched =
             Action.then_get_response(
               <<0x87, 3, 1, 1, @oad2::binary, 0, 0, @oad1::binary, 0, 0, 0, 0>>,
               1,
               [{@omd1, @oad2}]
             )

    assert :unmatched =
             Action.then_get_response(
               <<0x87, 3, 1, 1, @omd1::binary, 0, 0, @oad1::binary, 0, 0, 0, 0>>,
               1,
               [{@omd1, @oad2}]
             )

    assert {:ok, {:remote_error, 2}, _} =
             Action.then_get_response(<<0xEE, 1, 2, 0, 0>>, 1, [{@omd1, @oad2}])

    assert {:error, :invalid_get_request} =
             Get.encode_record_request(99, @oad1, :none, [])

    assert {:error, :invalid_get_request} = Get.encode_record_list_request(1, [])
    assert {:error, :invalid_get_request} = Get.encode_next_request(99, 0)
    assert {:error, :invalid_get_request} = Get.encode_md5_request(99, @oad1)

    assert :unmatched =
             Get.record_list_response(
               <<0x85, 4, 1, 1, @oad2::binary, 0, 0, 3, 0, 0>>,
               1,
               [@oad1]
             )

    assert {:ok, {:remote_error, 2}, _} =
             Get.record_response(<<0xEE, 1, 2, 0, 0>>, 1, @oad1)

    assert {:ok, {:remote_error, 2}, _} =
             Get.record_list_response(<<0xEE, 1, 2, 0, 0>>, 1, [@oad1])

    assert {:ok, {:remote_error, 2}, _} =
             Get.next_response(<<0xEE, 1, 2, 0, 0>>, 1)

    assert {:ok, {:remote_error, 2}, _} =
             Get.md5_response(<<0xEE, 1, 2, 0, 0>>, 1, @oad1)

    # Telemetry normalize_context keyword/invalid and raw_frame disabled/enabled toggle
    assert %{a: 1, b: "ok"} == Telemetry.normalize_context(a: 1, b: "ok", c: %{})
    assert %{} == Telemetry.normalize_context([1, 2, 3])
    assert %{} == Telemetry.normalize_context(:bad)
    Telemetry.set_raw_frame(true)
    assert Telemetry.raw_frame_enabled?()
    Telemetry.set_raw_frame(false)

    # Server put_object and wildcard match + max_clients rejection
    {:ok, srv} = Server.start_link(address: @addr, max_clients: 1)
    on_exit(fn -> if Process.alive?(srv), do: Server.stop(srv) end)
    :ok = Server.put_object(srv, @oad1, {:unsigned, 7})
    port = Server.port(srv)

    {:ok, c1} =
      Client.open({{127, 0, 0, 1}, port}, %Address{
        type: :wildcard,
        server: <<0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA>>
      })

    assert {:ok, {:data, {:unsigned, 7}}, c1} = Client.get(c1, @oad1)
    {:ok, c2} = Client.open({{127, 0, 0, 1}, port}, @addr)
    assert {:error, :closed, _} = Client.get(c2, @oad1, 200)
    Client.close(c1)

    # Connection error & flush on closed + raw_frame rx path
    {:ok, conn_bus} =
      VirtualBus.start_link(name: :"conn_cov_#{System.unique_integer([:positive])}")

    on_exit(fn -> if Process.alive?(conn_bus), do: GenServer.stop(conn_bus) end)
    {:ok, c_rx} = Connection.open(conn_bus, transport: Virtual)
    {:ok, c_tx} = Connection.open(conn_bus, transport: Virtual)
    Telemetry.set_raw_frame(true)
    on_exit(fn -> Telemetry.set_raw_frame(false) end)

    :ok =
      Connection.send_frame(c_tx, %Frame{
        version: 2017,
        control: 0x43,
        address: @addr,
        payload: <<5, 1, 1, @oad1::binary, 0>>
      })

    assert {:ok, %Frame{}, c_rx} = Connection.receive_frame(c_rx, 1_000)
    assert {:error, :timeout, c_rx} = Connection.receive_frame(c_rx, 0)
    assert {:ok, c_rx} = Connection.flush(c_rx)
    c_rx = Connection.close(c_rx)

    assert {:error, :closed} =
             Connection.send_frame(c_rx, %Frame{version: 2017, control: 0x43, address: @addr})

    assert {:error, :closed} = Connection.flush(c_rx)
    assert {:error, :closed, _} = Connection.receive_frame(c_rx, 10)
    Connection.close(c_tx)

    # Data bare encode/decode error branches & APDU time_tag encoding
    assert {:ok, <<1, 0::56, 1, 0, 10>>} =
             APDU.encode_time_tag(%{sent_at: <<0::56>>, delay: {1, 10}})

    assert {:error, :invalid_time_tag} = APDU.encode_time_tag(:bad)
    assert {:error, :invalid_data} = Data.encode_csd(:bad)
    assert {:error, :invalid_data} = Data.encode_rsd(:bad)
    assert {:error, :invalid_data} = Data.encode_ms(:bad)
    assert {:error, :invalid_data} = Data.encode({:sid, {:bad, <<>>}})
    assert {:error, :invalid_data} = Data.encode({:road, {:bad, []}})
    assert {:error, :invalid_data} = Data.encode({:ms, {:user_types, [999]}})
    assert {:error, :invalid_data} = Data.encode({:ms, {:config_indices, [-1]}})
    assert {:error, :invalid_data} = Data.encode({:ms, {:addresses, [<<1>>]}})

    # Transport.TCP invalid target
    assert {:error, :invalid_target} = TCP.open(:bad, [])
  end

  def collect_bus(event, measurements, %{bus_pid: bus} = metadata, {pid, bus}) do
    send(pid, {event, measurements, metadata})
  end

  def collect_bus(_, _, _, _), do: :ok

  def collect(event, measurements, metadata, pid) do
    if pid == self(), do: send(pid, {event, measurements, metadata})
  end
end
