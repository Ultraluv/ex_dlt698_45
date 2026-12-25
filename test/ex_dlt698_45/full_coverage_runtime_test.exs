defmodule ExDlt69845.FullCoverageRuntimeTest do
  use ExUnit.Case, async: false
  import ExUnit.CaptureLog

  alias ExDlt69845.{Client, Connection, Frame, Server, Session, VirtualBus}
  alias ExDlt69845.Frame.{Address, Fragment, Management}
  alias ExDlt69845.Transport.{Serial, Virtual}

  @addr %Address{server: <<0x12, 0x34, 0x56, 0x78, 0x90, 0x12>>}
  @oad1 <<0x20, 0x0F, 0x02, 0x00>>
  @oad2 <<0x20, 0x00, 0x02, 0x01>>
  @omd1 <<0x00, 0x10, 0x01, 0x00>>
  @rec_oad <<0x50, 0x04, 0x02, 0x00>>

  defmodule ScriptTransport do
    @behaviour ExDlt69845.Transport

    @impl true
    def open({:fail, reason}, _), do: {:error, reason}
    def open(agent, _), do: {:ok, agent}

    @impl true
    def write(agent, bytes) do
      Agent.get_and_update(agent, fn state ->
        {reply, rest} =
          case state.writes do
            [r | tail] -> {r, tail}
            [] -> {:ok, []}
          end

        {reply, %{state | writes: rest, sent: state.sent ++ [bytes]}}
      end)
    end

    @impl true
    def read(agent, _timeout) do
      Agent.get_and_update(agent, fn state ->
        case state.reads do
          [r | tail] -> {r, %{state | reads: tail}}
          [] -> {{:error, :timeout}, state}
        end
      end)
    end

    @impl true
    def flush(agent) do
      Agent.get_and_update(agent, fn state ->
        case state.flushes do
          [r | tail] -> {r, %{state | flushes: tail}}
          [] -> {:ok, state}
        end
      end)
    end

    @impl true
    def close(_agent), do: :ok
  end

  defmodule NoFlushTransport do
    @behaviour ExDlt69845.Transport
    @impl true
    def open(x, _), do: {:ok, x}
    @impl true
    def write(_, _), do: :ok
    @impl true
    def read(_, _), do: {:error, :timeout}
    @impl true
    def close(_), do: :ok
  end

  defmodule CrashingSecurity do
    @behaviour ExDlt69845.SecurityProvider
    @impl true
    def protect(_, _), do: raise("worker boom")
    @impl true
    def unprotect(_, _), do: {:ok, <<>>}
  end

  defmodule PassSecurity do
    @behaviour ExDlt69845.SecurityProvider
    @impl true
    def protect(apdu, _), do: {:ok, %{body: {:plaintext, apdu}, auth: {:rn, <<1, 2>>}}}
    @impl true
    def unprotect(%{body: {:plaintext, apdu}}, _), do: {:ok, apdu}
  end

  defp start_script(opts) do
    {:ok, agent} =
      Agent.start_link(fn ->
        %{
          writes: Keyword.get(opts, :writes, []),
          reads: Keyword.get(opts, :reads, []),
          flushes: Keyword.get(opts, :flushes, []),
          sent: []
        }
      end)

    agent
  end

  defp encode!(frame) do
    {:ok, wire} = ExDlt69845.encode_frame(frame)
    wire
  end

  test "100% coverage for VirtualBus, Transport.Virtual, Transport.Serial, Connection" do
    # VirtualBus default-arity APIs + fail-fast guards
    {:ok, default_bus} = VirtualBus.get_or_start()
    assert :ok = VirtualBus.attach(self())
    assert self() in VirtualBus.peers()
    assert :ok = VirtualBus.broadcast(self(), <<1>>)
    assert :ok = VirtualBus.detach(self())
    GenServer.stop(default_bus)
    {:ok, b2} = VirtualBus.start_link()
    GenServer.stop(b2)

    # Transport.Virtual remaining branches: dead bus init, bus monitor :DOWN waking blocked reader,
    # write/read after bus stops, waiter closed on terminate, and closing an already-dead endpoint
    dead_bus = spawn(fn -> :ok end)
    Process.sleep(5)
    Process.flag(:trap_exit, true)
    capture_log(fn -> assert {:error, :dead} = Virtual.open(dead_bus, []) end)

    {:ok, bus} = VirtualBus.start_link(name: :"tv_edge_#{System.unique_integer([:positive])}")
    {:ok, ep} = Virtual.open(bus, [])

    # Start a blocked :infinity reader, then close ep -> waiter gets {:error, :closed}
    reader = Task.async(fn -> Virtual.read(ep, :infinity) end)
    Process.sleep(15)
    assert :ok = Virtual.close(ep)
    assert {:error, :closed} = Task.await(reader)
    # Close already dead endpoint
    assert :ok = Virtual.close(ep)

    # Stopping the bus wakes a parked reader via Process.monitor :DOWN, then read/write return :closed
    {:ok, ep2} = Virtual.open(bus, [])
    bus_waiter = Task.async(fn -> Virtual.read(ep2, :infinity) end)
    Process.sleep(15)
    GenServer.stop(bus)
    assert {:error, :closed} = Task.await(bus_waiter)
    assert {:error, :closed} = Virtual.read(ep2, 10)
    assert {:error, :closed} = Virtual.write(ep2, <<1>>)
    assert :ok = Virtual.close(ep2)

    # Transport.Serial remaining branches: driver open/write error,
    # nil/invalid hooks, and no-flush driver
    assert {:error, :invalid_serial_options} =
             Serial.open("/dev/ttyS0", driver: ScriptTransport, before_write: :bad)

    assert {:error, :boom} = Serial.open({:fail, :boom}, driver: ScriptTransport)

    fail_write = start_script(writes: [{:error, :eio}])
    {:ok, s1} = Serial.open(fail_write, driver: ScriptTransport)
    assert {:error, :eio} = Serial.write(s1, <<1, 2>>)
    assert :ok = Serial.close(s1)

    {:ok, s2} = Serial.open(:ok, driver: NoFlushTransport)
    assert :ok = Serial.flush(s2)
    assert :ok = Serial.close(s2)

    # Connection remaining branches: no-flush transport, flush error, prepend_frames([]),
    # and receive_until timeout after partial chunk
    {:ok, c_no_flush} = Connection.open(:ok, transport: NoFlushTransport)
    assert {:ok, c_no_flush} = Connection.flush(c_no_flush)
    assert c_no_flush == Connection.prepend_frames(c_no_flush, [])
    Connection.close(c_no_flush)

    bad_flush = start_script(flushes: [{:error, :flush_fail}], reads: [{:ok, <<0x68, 0x20>>}])
    {:ok, c_bf} = Connection.open(bad_flush, transport: ScriptTransport)
    assert {:error, :flush_fail} = Connection.flush(c_bf)
    assert {:error, :timeout, c_bf} = Connection.receive_frame(c_bf, 0)
    Connection.close(c_bf)
  end

  test "100% coverage for Client remaining branches" do
    # 1. get_scaled with unknown OAD (info == nil) and DAR return
    unknown_oad = <<0x99, 0x99, 0x02, 0x00>>

    r_num =
      encode!(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x85, 1, 1, unknown_oad::binary, 1, 17, 50, 0, 0>>
      })

    r_dar =
      encode!(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x85, 1, 2, unknown_oad::binary, 0, 4, 0, 0>>
      })

    ag = start_script(reads: [{:ok, r_num}, {:ok, r_dar}])
    {:ok, c} = Client.open(ag, @addr, transport: ScriptTransport, security_provider: PassSecurity)
    assert {:ok, {:scaled, 5.0, nil}, c} = Client.get_scaled(c, unknown_oad, scaler: -1)
    assert {:ok, {:dar, 4}, c} = Client.get_scaled(c, unknown_oad)

    # link_request bypasses security_provider (maybe_protect(:link))
    link_resp =
      encode!(%Frame{
        version: 2017,
        control: 0xC1,
        address: @addr,
        payload: <<0x81, 3, 0x80, 0::240>>
      })

    Agent.update(ag, &%{&1 | reads: [{:ok, link_resp}]})
    assert {:ok, {:link, %{result: 0}}, c} = Client.link_request(c, :heartbeat, 60, <<0::80>>)
    Client.close(c)

    # 2. flush failure in request/5
    ag_fl = start_script(flushes: [{:error, :flush_err}])

    {:ok, c_fl} =
      Client.open(ag_fl, @addr, transport: ScriptTransport, flush_before_request: true)

    assert {:error, :flush_err, _} = Client.get(c_fl, @oad1)

    # 3. max_fragment_payload: single-frame ok & write failure
    ag_sf =
      start_script(
        writes: [:ok, {:error, :ewrite}],
        reads: [
          {:ok,
           encode!(%Frame{
             version: 2017,
             control: 0xC3,
             address: @addr,
             payload: <<0x85, 1, 1, @oad1::binary, 0, 3, 0, 0>>
           })}
        ]
      )

    {:ok, c_sf} = Client.open(ag_sf, @addr, transport: ScriptTransport, max_fragment_payload: 100)
    assert {:ok, {:dar, 3}, c_sf} = Client.get(c_sf, @oad1)
    assert {:error, :ewrite, _} = Client.get(c_sf, @oad1)

    # 4. Fragmented send: write errors on non-last & last, ACK loops (wrong addr ACK, non-ACK),
    # direct app reply on last, and ACK timeout
    other_ack0 =
      encode!(%Frame{
        version: 2017,
        control: 0xE3,
        address: %{@addr | client: 5},
        fragment: %Fragment{type: :ack, sequence: 0}
      })

    non_ack =
      encode!(%Frame{
        version: 2017,
        control: 0xC3,
        address: %{@addr | client: 5},
        payload: <<0xEE, 9, 2, 0, 0>>
      })

    good_ack0 =
      encode!(%Frame{
        version: 2017,
        control: 0xE3,
        address: @addr,
        fragment: %Fragment{type: :ack, sequence: 0}
      })

    other_ack1 =
      encode!(%Frame{
        version: 2017,
        control: 0xE3,
        address: %{@addr | client: 5},
        fragment: %Fragment{type: :ack, sequence: 1}
      })

    direct_app =
      encode!(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x85, 1, 1, @oad1::binary, 0, 3, 0, 0>>
      })

    ag_f1 =
      start_script(
        reads: [
          {:ok, other_ack0},
          {:ok, non_ack},
          {:ok, good_ack0},
          {:ok, other_ack1},
          {:ok, direct_app}
        ]
      )

    {:ok, c_f1} = Client.open(ag_f1, @addr, transport: ScriptTransport, max_fragment_payload: 4)
    assert {:ok, {:dar, 3}, _} = Client.get(c_f1, @oad1)

    # Write failure on first fragment, write failure on last fragment, timeout on first ACK, timeout on last ACK
    ag_fe1 = start_script(writes: [{:error, :w1}])
    {:ok, c_fe1} = Client.open(ag_fe1, @addr, transport: ScriptTransport, max_fragment_payload: 4)
    assert {:error, :w1, _} = Client.get(c_fe1, @oad1)

    ag_fe2 = start_script(writes: [:ok, {:error, :w2}], reads: [{:ok, good_ack0}])
    {:ok, c_fe2} = Client.open(ag_fe2, @addr, transport: ScriptTransport, max_fragment_payload: 4)
    assert {:error, :w2, _} = Client.get(c_fe2, @oad1)

    ag_ft1 = start_script(reads: [{:error, :timeout}])
    {:ok, c_ft1} = Client.open(ag_ft1, @addr, transport: ScriptTransport, max_fragment_payload: 4)
    assert {:error, :timeout, _} = Client.get(c_ft1, @oad1, 5)

    ag_ft2 = start_script(reads: [{:ok, good_ack0}, {:error, :timeout}])
    {:ok, c_ft2} = Client.open(ag_ft2, @addr, transport: ScriptTransport, max_fragment_payload: 4)
    assert {:error, :timeout, _} = Client.get(c_ft2, @oad1, 5)

    # Immediate deadline expiration inside await_fragment_ack / await_last_fragment_ack / await
    ag_slow = start_script(reads: [{:ok, non_ack}])
    {:ok, c_sl} = Client.open(ag_slow, @addr, transport: ScriptTransport, max_fragment_payload: 4)
    # 1ms deadline with slow frames forces deadline <= now
    Agent.update(ag_slow, fn s -> %{s | reads: List.duplicate({:ok, non_ack}, 500)} end)
    assert {:error, :timeout, _} = Client.get(c_sl, @oad1, 1)

    ag_slow2 = start_script(reads: [{:ok, good_ack0} | List.duplicate({:ok, other_ack1}, 500)])

    {:ok, c_sl2} =
      Client.open(ag_slow2, @addr, transport: ScriptTransport, max_fragment_payload: 4)

    assert {:error, :timeout, _} = Client.get(c_sl2, @oad1, 1)

    ag_slow3 = start_script(reads: List.duplicate({:ok, non_ack}, 500))
    {:ok, c_sl3} = Client.open(ag_slow3, @addr, transport: ScriptTransport)
    assert {:error, :timeout, _} = Client.get(c_sl3, @oad1, 1)

    # 5. Receive fragmentation edge branches: duplicate fragment, wrong-envelope fragment,
    # bad sequence fragment, and ACK send errors on continue/duplicate/complete
    frag_first =
      encode!(%Frame{
        version: 2017,
        control: 0xE3,
        address: @addr,
        fragment: %Fragment{type: :first, sequence: 0},
        payload: <<0x85, 1, 1, @oad1::binary>>
      })

    frag_mid =
      encode!(%Frame{
        version: 2017,
        control: 0xE3,
        address: @addr,
        fragment: %Fragment{type: :middle, sequence: 1},
        payload: <<0, 3>>
      })

    frag_last =
      encode!(%Frame{
        version: 2017,
        control: 0xE3,
        address: @addr,
        fragment: %Fragment{type: :last, sequence: 2},
        payload: <<0, 0>>
      })

    frag_other =
      encode!(%Frame{
        version: 2017,
        control: 0xE3,
        address: %{@addr | client: 7},
        fragment: %Fragment{type: :first, sequence: 0},
        payload: <<1>>
      })

    stray_ack =
      encode!(%Frame{
        version: 2017,
        control: 0xE3,
        address: @addr,
        fragment: %Fragment{type: :ack, sequence: 0}
      })

    # Wrong envelope fragment + stray ack + first + mid + duplicate mid + last
    ag_rx =
      start_script(
        reads: [
          {:ok, frag_other},
          {:ok, stray_ack},
          {:ok, frag_first},
          {:ok, frag_mid},
          {:ok, frag_mid},
          {:ok, frag_last}
        ]
      )

    {:ok, c_rx} = Client.open(ag_rx, @addr, transport: ScriptTransport)
    assert {:ok, {:dar, 3}, _} = Client.get(c_rx, @oad1)

    # Bad fragment sequence -> error
    ag_rx_bad = start_script(reads: [{:ok, frag_mid}])
    {:ok, c_rx_bad} = Client.open(ag_rx_bad, @addr, transport: ScriptTransport)
    assert {:error, :unexpected_sequence, _} = Client.get(c_rx_bad, @oad1)

    # ACK write failure on :continue, :duplicate, :complete
    ag_ack_fail1 = start_script(writes: [:ok, {:error, :e1}], reads: [{:ok, frag_first}])
    {:ok, c_af1} = Client.open(ag_ack_fail1, @addr, transport: ScriptTransport)
    assert {:error, :e1, _} = Client.get(c_af1, @oad1)

    ag_ack_fail2 =
      start_script(
        writes: [:ok, :ok, :ok, {:error, :e2}],
        reads: [{:ok, frag_first}, {:ok, frag_mid}, {:ok, frag_mid}]
      )

    {:ok, c_af2} = Client.open(ag_ack_fail2, @addr, transport: ScriptTransport)
    assert {:error, :e2, _} = Client.get(c_af2, @oad1)

    ag_ack_fail3 =
      start_script(
        writes: [:ok, :ok, :ok, {:error, :e3}],
        reads: [{:ok, frag_first}, {:ok, frag_mid}, {:ok, frag_last}]
      )

    {:ok, c_af3} = Client.open(ag_ack_fail3, @addr, transport: ScriptTransport)
    assert {:error, :e3, _} = Client.get(c_af3, @oad1)

    # 6. match_rescued branches: unmatched rescued frame + remote_error rescued + invalid payload rescued
    stalled =
      binary_part(
        encode!(%Frame{
          version: 2017,
          control: 0xC3,
          address: @addr,
          payload: :binary.copy(<<1>>, 80)
        }),
        0,
        18
      )

    rem_err =
      encode!(%Frame{version: 2017, control: 0xC3, address: @addr, payload: <<0xEE, 1, 2, 0, 0>>})

    bad_get =
      encode!(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x85, 1, 1, @oad1::binary, 9>>
      })

    ag_r1 = start_script(reads: [{:ok, stalled <> non_ack <> rem_err}, {:error, :timeout}])
    {:ok, c_r1} = Client.open(ag_r1, @addr, transport: ScriptTransport)
    assert {:error, {:remote_error, 2}, _} = Client.get(c_r1, @oad1, 100)

    ag_r2 = start_script(reads: [{:ok, stalled <> bad_get}, {:error, :timeout}])
    {:ok, c_r2} = Client.open(ag_r2, @addr, transport: ScriptTransport)
    assert {:error, :invalid_get_response, _} = Client.get(c_r2, @oad1, 100)

    # 7. 2026 QoS!=0 check_link_envelope fallback + wildcard mismatch & nibble exact match
    v26_q1 =
      encode!(%Frame{
        version: 2026,
        control: 0x04,
        management: %Management{qos: 1},
        address: @addr,
        payload: <<0x85, 1, 1, @oad1::binary, 0, 3, 0, 0>>
      })

    v26_ok =
      encode!(%Frame{
        version: 2026,
        control: 0x07,
        management: %Management{qos: 0},
        address: @addr,
        payload: <<0x85, 1, 1, @oad1::binary, 0, 3, 0, 0>>
      })

    ag_26 = start_script(reads: [{:ok, v26_q1}, {:ok, v26_ok}])

    {:ok, c_26} =
      Client.open(
        ag_26,
        %Address{type: :wildcard, server: <<0x12, 0x34, 0xAA, 0xAA, 0xAA, 0xAA>>},
        version: 2026,
        transport: ScriptTransport
      )

    # Also test wildcard non-matching address length (broadcast 1-byte server)
    v26_bc =
      encode!(%Frame{
        version: 2026,
        control: 0x07,
        management: %Management{qos: 0},
        address: %Address{type: :broadcast, server: <<0xAA>>, logical: nil},
        payload: <<1>>
      })

    Agent.update(ag_26, fn s -> %{s | reads: [{:ok, v26_bc}, {:ok, v26_q1}, {:ok, v26_ok}]} end)
    assert {:ok, {:dar, 3}, _} = Client.get(c_26, @oad1)
  end

  test "100% coverage for Session and Server remaining branches" do
    # 1. Session: 2017 report auto-ACK, auto_ack_report: false, invalid report payload,
    # active heartbeat success, worker crash, terminate with in-flight worker, unknown handle_info
    {:ok, bus} = VirtualBus.start_link(name: :"sess_100_#{System.unique_integer([:positive])}")
    on_exit(fn -> if Process.alive?(bus), do: GenServer.stop(bus) end)

    {:ok, s17} =
      Session.start_link(
        target: bus,
        address: @addr,
        heartbeat_interval_ms: 30,
        client_options: [transport: Virtual, version: 2017, flush_before_request: false]
      )

    {:ok, peer} = Connection.open(bus, transport: Virtual)

    # First heartbeat times out (covers passive heartbeat {:error, reason} branch),
    # then send 2017 report + invalid report
    :ok =
      Connection.send_frame(peer, %Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x88, 1, 1, 1, @oad1::binary, 1, 17, 5, 0, 0>>
      })

    assert {:ok, {:list, 1, _}, _} = Session.poll_report(s17)

    assert {:ok, %Frame{version: 2017, payload: <<0x08, 1, 1, _::binary>>}, peer} =
             Connection.receive_frame(peer, 1_000)

    :ok =
      Connection.send_frame(peer, %Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x00>>
      })

    assert {:error, :invalid_report_notification} = Session.poll_report(s17, 1_000)
    Session.close(s17)

    # Report auto-ACK write failure is propagated instead of silently ignored
    rep_wire =
      encode!(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x88, 1, 1, 1, @oad1::binary, 1, 17, 5, 0, 0>>
      })

    ag_ack_err = start_script(reads: [{:ok, rep_wire}], writes: [{:error, :eio}])

    {:ok, s_ack_err} =
      Session.start_link(
        target: ag_ack_err,
        address: @addr,
        client_options: [transport: ScriptTransport]
      )

    assert {:error, :eio} = Session.poll_report(s_ack_err, 500)
    Session.close(s_ack_err)

    # Passive session heartbeat error path (write returns :closed -> stops rescheduling)
    ag_hb_err = start_script(writes: [{:error, :closed}])

    {:ok, s_hbe} =
      Session.start_link(
        target: ag_hb_err,
        address: @addr,
        heartbeat_interval_ms: 10,
        client_options: [transport: ScriptTransport]
      )

    Process.sleep(30)
    Session.close(s_hbe)

    assert {:stop, :boom} =
             Session.init(
               target: {:fail, :boom},
               address: @addr,
               client_options: [transport: ScriptTransport]
             )

    # auto_ack_report: false
    {:ok, s_noack} =
      Session.start_link(
        target: bus,
        address: @addr,
        auto_ack_report: false,
        client_options: [transport: Virtual]
      )

    :ok =
      Connection.send_frame(peer, %Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x88, 3, 1, @oad1::binary, 0, 0, 0>>
      })

    assert {:ok, {:trans_data, 1, @oad1, []}, _} = Session.poll_report(s_noack, 1_000)
    Session.close(s_noack)

    # Active session: heartbeat {:ok, ...} branch + terminate while in_flight worker is alive
    {:ok, s_act} =
      Session.start_link(
        target: bus,
        address: @addr,
        active: true,
        heartbeat_interval_ms: 25,
        client_options: [transport: Virtual, flush_before_request: false]
      )

    # Answer active heartbeat so {:ok, result, updated} + reschedule path is hit
    {:ok, %Frame{payload: <<0x01, hb_piid, 1, _::binary>>}, peer} =
      Connection.receive_frame(peer, 1_000)

    :ok =
      Connection.send_frame(peer, %Frame{
        version: 2017,
        control: 0xC1,
        address: @addr,
        payload: <<0x81, hb_piid, 0x80, 0::240>>
      })

    Process.sleep(15)

    # Start an in-flight call -> reconnect returns :busy, then closing terminates active worker
    assert :ok = Session.get(s_act, @oad1, 5_000)
    assert {:error, :busy} = Session.reconnect(s_act)
    assert :ok = Session.close(s_act)

    # Session reconnect success (rescheduling heartbeat timer) and reconnect failure on dead bus
    {:ok, rc_bus} = VirtualBus.start_link(name: :"rc_bus_#{System.unique_integer([:positive])}")

    {:ok, s_rc} =
      Session.start_link(
        target: rc_bus,
        address: @addr,
        heartbeat_interval_ms: 5_000,
        client_options: [transport: Virtual]
      )

    assert :ok = Session.reconnect(s_rc)
    GenServer.stop(rc_bus)
    capture_log(fn -> assert {:error, :dead} = Session.reconnect(s_rc) end)
    Session.close(s_rc)

    # Session stop_on_close: true stops with :closed on passive request and heartbeat close
    Process.flag(:trap_exit, true)
    ag_stop1 = start_script(writes: [{:error, :closed}])

    {:ok, s_stop1} =
      Session.start_link(
        target: ag_stop1,
        address: @addr,
        stop_on_close: true,
        client_options: [transport: ScriptTransport]
      )

    ref1 = Process.monitor(s_stop1)

    capture_log(fn ->
      assert {:error, :closed} = Session.get(s_stop1, @oad1, 100)
      assert_receive {:DOWN, ^ref1, :process, ^s_stop1, :closed}, 500
    end)

    ag_stop2 = start_script(writes: [{:error, :closed}])

    {:ok, s_stop2} =
      Session.start_link(
        target: ag_stop2,
        address: @addr,
        stop_on_close: true,
        heartbeat_interval_ms: 10,
        client_options: [transport: ScriptTransport]
      )

    ref2 = Process.monitor(s_stop2)

    capture_log(fn ->
      assert_receive {:DOWN, ^ref2, :process, ^s_stop2, :closed}, 500
    end)

    # Active session worker crash -> hits {:DOWN, monitor, ...}
    {:ok, s_crash} =
      Session.start_link(
        target: bus,
        address: @addr,
        active: true,
        client_options: [transport: Virtual, security_provider: CrashingSecurity]
      )

    capture_log(fn ->
      assert :ok = Session.get(s_crash, @oad1, 500)
      assert_receive {:ex_dlt698_45, %{op: :get}, {:error, {:worker_exited, _}}}, 1_000
    end)

    assert :ok = Session.close(s_crash)
    Connection.close(peer)

    # 2. Server remaining branches: start_link/0 default, port already in use, handle_info(_msg),
    #    bad payloads, no-address 2026 frame, broadcast bad payload, record_handler nil/dar/invalid,
    #    write_callback :ok/other/missing, bad object encode, bad action_handler encode
    {:ok, default_srv} = Server.start_link()
    busy_port = Server.port(default_srv)
    Process.flag(:trap_exit, true)
    capture_log(fn -> assert {:error, :eaddrinuse} = Server.start_link(port: busy_port) end)

    # Exercise malformed/edge APDUs against default_srv (has no record_handler, no action_handler)
    {:ok, conn} = Connection.open({{127, 0, 0, 1}, busy_port})
    srv_addr = %Address{server: <<0, 0, 0, 0, 0, 0>>}

    # 2026 frame with address: nil -> hits address_target_mode(nil, _)
    :ok =
      Connection.send_frame(conn, %Frame{
        version: 2026,
        control: 0x04,
        management: %Management{},
        address: nil,
        payload: <<5, 1, 1, @oad1::binary, 0>>
      })

    assert {:ok, %Frame{payload: <<0x85, 1, 1, @oad1::binary, 0, 4, 0, 0>>}, conn} =
             Connection.receive_frame(conn, 1_000)

    # Malformed APDUs: bad GET List/Record, no record_handler GET Record, bad SET/SET List,
    # bad ACTION/ACTION List, unknown single-byte tag, empty/bad LINK/broadcast (:noreply)
    malformed_with_reply = [
      <<0x05, 2, 1, 5, 1, 2>>,
      <<0x05, 3, 2, @rec_oad::binary, 99>>,
      <<0x05, 3, 3, @rec_oad::binary, 0, 0, 0>>,
      <<0x06, 1, 4, @oad1::binary, 99>>,
      <<0x06, 2, 5, 1, @oad1::binary, 99>>,
      <<0x06, 2, 6, 1, 1, 2>>,
      <<0x07, 1, 7, @omd1::binary, 99>>,
      <<0x07, 2, 8, 1, @omd1::binary, 99>>,
      <<0x07, 2, 9, 1, 1, 2>>,
      <<0x77, 10, 0>>
    ]

    conn =
      Enum.reduce(malformed_with_reply, conn, fn p, conn ->
        :ok =
          Connection.send_frame(conn, %Frame{
            version: 2017,
            control: 0x43,
            address: srv_addr,
            payload: p
          })

        {:ok, _resp, conn} = Connection.receive_frame(conn, 1_000)
        conn
      end)

    # :noreply paths (empty payload, bad LINK, broadcast empty payload)
    :ok =
      Connection.send_frame(conn, %Frame{
        version: 2017,
        control: 0x43,
        address: srv_addr,
        payload: <<>>
      })

    :ok =
      Connection.send_frame(conn, %Frame{
        version: 2017,
        control: 0x41,
        address: srv_addr,
        payload: <<0x01, 0>>
      })

    :ok =
      Connection.send_frame(conn, %Frame{
        version: 2017,
        control: 0x43,
        address: %Address{type: :broadcast, server: <<0xAA>>},
        payload: <<>>
      })

    # Unencodable object value stored in server -> DAR 255
    :ok = Server.put_object(default_srv, @oad2, {:bad_type, :boom})

    :ok =
      Connection.send_frame(conn, %Frame{
        version: 2017,
        control: 0x43,
        address: srv_addr,
        payload: <<5, 1, 11, @oad2::binary, 0>>
      })

    assert {:ok, %Frame{payload: <<0x85, 1, 11, @oad2::binary, 0, 255, 0, 0>>}, conn} =
             Connection.receive_frame(conn, 1_000)

    Connection.close(conn)
    Server.stop(default_srv)

    # Server callback/handler return variants: write_callback (:ok, :unexpected, missing),
    # record_handler ({:dar, 5}, {:rows, [:bad_row]}, :other), action_handler bad Data
    {:ok, srv2} =
      Server.start_link(
        address: @addr,
        write_mode: :callback,
        write_callback: fn
          @oad1, _ -> :ok
          @oad2, _ -> :weird
        end,
        action_handler: fn @omd1, _ -> {0, {:data, {:bad_tag, 1}}} end,
        record_handler: fn
          @rec_oad, {:selector9, 1}, _ -> {:dar, 5}
          @rec_oad, {:selector9, 2}, _ -> {:rows, [:not_a_list_row]}
          @rec_oad, {:selector9, 3}, _ -> :weird
        end
      )

    p2 = Server.port(srv2)
    {:ok, c_s2} = Client.open({{127, 0, 0, 1}, p2}, @addr)
    assert {:ok, {:dar, 0}, c_s2} = Client.set(c_s2, @oad1, {:unsigned, 1})
    assert {:ok, {:dar, 255}, c_s2} = Client.set(c_s2, @oad2, {:unsigned, 1})
    assert {:ok, {:action, 0, nil}, c_s2} = Client.action(c_s2, @omd1, nil)

    assert {:ok, {:record, %{result: {:dar, 5}}}, c_s2} =
             Client.get_record(c_s2, @rec_oad, {:selector9, 1}, [{:oad, @oad1}])

    assert {:ok, {:record, %{result: {:dar, 255}}}, c_s2} =
             Client.get_record(c_s2, @rec_oad, {:selector9, 2}, [{:oad, @oad1}])

    assert {:ok, {:record, %{result: {:dar, 255}}}, c_s2} =
             Client.get_record(c_s2, @rec_oad, {:selector9, 3}, [{:oad, @oad1}])

    Client.close(c_s2)
    Server.stop(srv2)

    # Server with write_mode: :callback but nil write_callback -> DAR 3
    {:ok, srv3} = Server.start_link(address: @addr, write_mode: :callback, write_callback: nil)
    {:ok, c_s3} = Client.open({{127, 0, 0, 1}, Server.port(srv3)}, @addr)
    assert {:ok, {:dar, 3}, c_s3} = Client.set(c_s3, @oad1, {:unsigned, 1})
    Client.close(c_s3)
    Server.stop(srv3)
  end
end
