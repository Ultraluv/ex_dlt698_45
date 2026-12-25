defmodule ExDlt69845.AuditRegressionTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.APDU.Security
  alias ExDlt69845.{Client, Connection, Frame, Server, Session, Telemetry, VirtualBus}
  alias ExDlt69845.Frame.Address
  alias ExDlt69845.Link.Fragmenter
  alias ExDlt69845.Transport.Virtual

  @addr %Address{server: <<0x12, 0x34, 0x56, 0x78, 0x90, 0x12>>}
  @other_addr %Address{server: <<0x99, 0x88, 0x77, 0x66, 0x55, 0x44>>}
  @freq_oad <<0x20, 0x0F, 0x02, 0x00>>
  @volt_oad <<0x20, 0x00, 0x02, 0x01>>
  @rec_oad <<0x50, 0x04, 0x02, 0x00>>

  defmodule TestSecurityProvider do
    @behaviour ExDlt69845.SecurityProvider

    @impl true
    def protect(apdu, _opts) do
      {:ok, %{body: {:plaintext, apdu}, auth: {:rn, <<1, 2, 3, 4>>}}}
    end

    @impl true
    def unprotect(%{body: {:plaintext, apdu}, mac: <<0xAA, 0xBB>>}, _opts) do
      {:ok, apdu}
    end

    def unprotect(_, _opts), do: {:error, :bad_mac}
  end

  test "Session active mode runs truly non-blocking and returns {:error, :busy} immediately" do
    {:ok, bus} = VirtualBus.start_link(name: :"busy_bus_#{System.unique_integer([:positive])}")
    on_exit(fn -> if Process.alive?(bus), do: GenServer.stop(bus) end)

    {:ok, session} =
      Session.start_link(
        target: bus,
        address: @addr,
        active: true,
        client_options: [transport: Virtual]
      )

    on_exit(fn -> if Process.alive?(session), do: Session.close(session) end)

    # First call starts an in-flight worker waiting for 200ms
    assert :ok = Session.get(session, @freq_oad, 200)

    # Second concurrent call must immediately get {:error, :busy} without blocking 200ms
    t0 = System.monotonic_time(:millisecond)
    assert {:error, :busy} = Session.get(session, @volt_oad, 200)
    assert System.monotonic_time(:millisecond) - t0 < 80

    assert_receive {:ex_dlt698_45, %{op: :get}, {:error, :timeout}}, 1_000
  end

  test "Telemetry raw_frame capture does not double-emit :frame :decode events" do
    id = make_ref()
    decode_event = [:ex_dlt698_45, :frame, :decode]
    raw_event = [:ex_dlt698_45, :raw_frame]
    :telemetry.attach_many(id, [decode_event, raw_event], &__MODULE__.collect/4, self())

    on_exit(fn ->
      :telemetry.detach(id)
      Telemetry.set_raw_frame_owner(nil)
    end)

    Telemetry.set_raw_frame_owner(self())
    wire = Base.decode16!("6817004305259448042324000EFC05010100000200005FDA16")
    Telemetry.raw_frame(:tx, :tcp, wire)

    assert_receive {^raw_event, _, %{bytes: ^wire, redacted?: false}}
    refute_received {^decode_event, _, _}
  end

  test "Server filters non-matching addresses, handles SET/ACTION list and GET Record, and closes clients on stop" do
    {:ok, server} =
      Server.start_link(
        address: @addr,
        objects: %{@freq_oad => {:long_unsigned, 5000}},
        record_handler: fn @rec_oad, _rsd, _rcsd -> {:rows, [[{:unsigned, 42}]]} end
      )

    port = Server.port(server)

    # Request addressed to another meter is ignored by Server
    {:ok, wrong_client} = Client.open({{127, 0, 0, 1}, port}, @other_addr)
    assert {:error, :timeout, _} = Client.get(wrong_client, @freq_oad, 80)

    # Request addressed to this meter succeeds for get_scaled, set_list, action_list, get_record
    {:ok, client} = Client.open({{127, 0, 0, 1}, port}, @addr)

    assert {:ok, {:scaled, freq, %{unit: "Hz"}}, client} = Client.get_scaled(client, "200F0200")
    assert_in_delta freq, 50.0, 0.001

    assert {:ok, {:list, [{@freq_oad, {:dar, 0}}, {@volt_oad, {:dar, 0}}]}, client} =
             Client.set_list(client, [
               {@freq_oad, {:long_unsigned, 5005}},
               {@volt_oad, {:long_unsigned, 2205}}
             ])

    assert {:ok, {:list, [{<<0, 0x10, 1, 0>>, {:action, 0, nil}}]}, client} =
             Client.action_list(client, [{<<0, 0x10, 1, 0>>, {:integer, 0}}])

    assert {:ok, {:record, %{oad: @rec_oad, result: {:rows, [[{:unsigned, 42}]]}}}, client} =
             Client.get_record(client, @rec_oad, {:selector9, 1}, [{:oad, @freq_oad}])

    # Stopping server cleanly closes connected client sockets
    :ok = Server.stop(server)
    assert {:error, :closed, _} = Client.get(client, @freq_oad, 200)
  end

  test "Client integrates transparent SecurityProvider protection and link-layer Fragmenter reassembly" do
    {:ok, bus} =
      VirtualBus.start_link(name: :"sec_frag_bus_#{System.unique_integer([:positive])}")

    on_exit(fn -> if Process.alive?(bus), do: GenServer.stop(bus) end)

    parent = self()

    responder =
      Task.async(fn ->
        {:ok, conn} = Connection.open(bus, transport: Virtual)
        send(parent, :peer_ready)

        {:ok, req_frame, conn} = Connection.receive_frame(conn, 2_000)
        # Verify request was wrapped in SECURITY-Request (0x10)
        assert <<0x10, _::binary>> = req_frame.payload

        # Build a SECURITY-Response (0x90) wrapping a GET-ResponseNormal and split it into 3 fragments
        inner_resp = <<0x85, 1, 1, @freq_oad::binary, 1, 18, 5000::16, 0, 0>>

        {:ok, sec_resp} =
          Security.encode_response(%{
            body: {:plaintext, inner_resp},
            mac: <<0xAA, 0xBB>>
          })

        full_resp = %Frame{version: 2017, control: 0xC3, address: @addr, payload: sec_resp}
        {:ok, [f1, f2, f3]} = Fragmenter.split(full_resp, 8)

        :ok = Connection.send_frame(conn, f1)

        {:ok, %Frame{fragment: %{type: :ack, sequence: 0}}, conn} =
          Connection.receive_frame(conn, 2_000)

        :ok = Connection.send_frame(conn, f2)

        {:ok, %Frame{fragment: %{type: :ack, sequence: 1}}, conn} =
          Connection.receive_frame(conn, 2_000)

        :ok = Connection.send_frame(conn, f3)

        # Client must also send ACK for the final (:last) fragment per §6.3.3.3
        {:ok, %Frame{fragment: %{type: :ack, sequence: 2}}, conn} =
          Connection.receive_frame(conn, 2_000)

        Connection.close(conn)
      end)

    assert_receive :peer_ready, 1_000

    {:ok, client} =
      Client.open(bus, @addr,
        transport: Virtual,
        security_provider: TestSecurityProvider
      )

    assert {:ok, {:data, {:long_unsigned, 5000}}, client} = Client.get(client, @freq_oad, 2_000)
    Task.await(responder)
    Client.close(client)
  end

  test "Client timeout recovery preserves trailing rescued frames in connection queue" do
    {:ok, bus} =
      VirtualBus.start_link(name: :"rescue_q_bus_#{System.unique_integer([:positive])}")

    on_exit(fn -> if Process.alive?(bus), do: GenServer.stop(bus) end)

    {:ok, client} = Client.open(bus, @addr, transport: Virtual, flush_before_request: false)

    {:ok, stalled_big} =
      ExDlt69845.encode_frame(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: :binary.copy(<<1>>, 100)
      })

    {:ok, r1} =
      ExDlt69845.encode_frame(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x85, 1, 1, @freq_oad::binary, 1, 17, 1, 0, 0>>
      })

    {:ok, r2} =
      ExDlt69845.encode_frame(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x85, 1, 2, @freq_oad::binary, 1, 17, 2, 0, 0>>
      })

    # Push truncated frame followed by BOTH r1 and r2 in one burst
    VirtualBus.broadcast(bus, self(), binary_part(stalled_big, 0, 18) <> r1 <> r2)

    # First get times out on read, rescues [r1, r2], matches r1, and keeps r2 queued!
    assert {:ok, {:data, {:unsigned, 1}}, client} = Client.get(client, @freq_oad, 40)

    # Second get immediately consumes preserved r2 from queue without any new wire bytes
    assert {:ok, {:data, {:unsigned, 2}}, client} = Client.get(client, @freq_oad, 40)
    Client.close(client)
  end

  defmodule FailingSecurityProvider do
    @behaviour ExDlt69845.SecurityProvider

    @impl true
    def protect(_apdu, _opts), do: {:error, :esam_busy}

    @impl true
    def unprotect(_resp, _opts), do: {:error, :esam_busy}
  end

  test "validates Client/Server options, keeps connection open on protect failure, and handles bad Server record cells safely" do
    assert {:error, :invalid_option} =
             Client.open({"127.0.0.1", 6980}, @addr, max_fragment_payload: 0)

    assert {:error, :invalid_option} =
             Client.open({"127.0.0.1", 6980}, @addr, security_provider: true)

    Process.flag(:trap_exit, true)
    assert {:error, :invalid_server_options} = Server.start_link(max_clients: 0)
    assert {:error, :invalid_server_options} = Server.start_link(write_mode: :invalid)

    # Server record_handler returning an invalid Data term must return DAR 255 without crashing
    {:ok, server} =
      Server.start_link(
        address: @addr,
        objects: %{@freq_oad => {:long_unsigned, 5000}},
        record_handler: fn @rec_oad, _rsd, _rcsd -> {:rows, [[{:invalid_tag, :boom}]]} end
      )

    on_exit(fn -> if Process.alive?(server), do: Server.stop(server) end)
    port = Server.port(server)

    {:ok, client} = Client.open({{127, 0, 0, 1}, port}, @addr)

    assert {:ok, {:record, %{oad: @rec_oad, result: {:dar, 255}}}, client} =
             Client.get_record(client, @rec_oad, {:selector9, 1}, [{:oad, @freq_oad}])

    # Server is still alive and serving subsequent requests
    assert {:ok, {:data, {:long_unsigned, 5000}}, client} = Client.get(client, @freq_oad)
    Client.close(client)

    # SecurityProvider protect failure does not close a healthy connection
    {:ok, bus} =
      VirtualBus.start_link(name: :"prot_fail_bus_#{System.unique_integer([:positive])}")

    on_exit(fn -> if Process.alive?(bus), do: GenServer.stop(bus) end)

    {:ok, sec_client} =
      Client.open(bus, @addr,
        transport: Virtual,
        security_provider: FailingSecurityProvider
      )

    assert {:error, :esam_busy, sec_client} = Client.get(sec_client, @freq_oad)
    # Still open: calling again returns :esam_busy rather than :closed
    assert {:error, :esam_busy, sec_client} = Client.get(sec_client, @freq_oad)
    Client.close(sec_client)
  end

  def collect(event, measurements, metadata, pid) do
    if pid == self(), do: send(pid, {event, measurements, metadata})
  end
end
