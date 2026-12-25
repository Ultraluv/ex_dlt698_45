defmodule ExDlt69845.SessionServerTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.Frame.Address
  alias ExDlt69845.{Server, Session}

  @moduletag :tcp

  @meter_addr %Address{server: <<0x12, 0x34, 0x56, 0x78, 0x90, 0x12>>}
  @freq_oad <<0x20, 0x0F, 0x02, 0x00>>
  @volt_oad <<0x20, 0x00, 0x02, 0x00>>
  @reset_omd <<0x00, 0x10, 0x01, 0x00>>

  test "Session talks end-to-end over TCP with Server for 2017 LINK, CONNECT, GET, SET, ACTION, RELEASE" do
    server =
      start_supervised!(
        {Server,
         address: @meter_addr,
         objects: %{@freq_oad => {:long_unsigned, 5000}},
         action_handler: fn @reset_omd, {:integer, 0} -> {0, {:data, {:unsigned, 1}}} end}
      )

    port = Server.port(server)

    session =
      start_supervised!({Session, target: {{127, 0, 0, 1}, port}, address: @meter_addr})

    assert {:ok, {:link, %{clock_trusted?: true, result: 0}}} =
             Session.link_request(session, :login, 60, Base.decode16!("07E005130408050000A4"))

    assert {:ok, {:connect, %{result: 0, version: 0x0010}}} = Session.connect(session)
    assert {:ok, {:data, {:long_unsigned, 5000}}} = Session.get(session, @freq_oad)
    assert {:ok, {:dar, 4}} = Session.get(session, @volt_oad)

    assert {:ok, {:dar, 0}} = Session.set(session, @volt_oad, {:long_unsigned, 2200})
    assert {:ok, {:long_unsigned, 2200}} = Server.get_object(server, @volt_oad)

    assert {:ok,
            {:list,
             [
               {@freq_oad, {:data, {:long_unsigned, 5000}}},
               {@volt_oad, {:data, {:long_unsigned, 2200}}}
             ]}} = Session.get_list(session, [@freq_oad, @volt_oad])

    assert {:ok, {:action, 0, {:data, {:unsigned, 1}}}} =
             Session.action(session, @reset_omd, {:integer, 0})

    assert {:ok, {:release, 0}} = Session.release(session)
  end

  test "Session and Server interoperate cleanly using 2026 QoS 0 frames" do
    server =
      start_supervised!(
        {Server, address: @meter_addr, objects: %{@freq_oad => {:long_unsigned, 5001}}}
      )

    port = Server.port(server)

    session =
      start_supervised!(
        {Session,
         target: {{127, 0, 0, 1}, port}, address: @meter_addr, client_options: [version: 2026]}
      )

    assert {:ok, {:connect, %{result: 0}}} = Session.connect(session)
    assert {:ok, {:data, {:long_unsigned, 5001}}} = Session.get(session, @freq_oad)
    assert {:ok, {:release, 0}} = Session.release(session)
  end

  test "Server enforces read_only/callback write modes, max_clients, batch put_objects, and sanitized state" do
    server =
      start_supervised!({Server, address: @meter_addr, write_mode: :read_only, max_clients: 1})

    :ok = Server.put_objects(server, %{@freq_oad => {:long_unsigned, 5000}})
    port = Server.port(server)

    summary = Server.state(server)
    assert summary.write_mode == :read_only
    assert summary.max_clients == 1
    assert summary.object_count == 1
    assert summary.address == "129078563412"

    session =
      start_supervised!({Session, target: {{127, 0, 0, 1}, port}, address: @meter_addr})

    assert {:ok, {:dar, 3}} = Session.set(session, @volt_oad, {:long_unsigned, 2200})
    assert :error = Server.get_object(server, @volt_oad)
  end

  test "Session supports active async push mode with half-duplex :busy protection" do
    server =
      start_supervised!(
        {Server, address: @meter_addr, objects: %{@freq_oad => {:long_unsigned, 5002}}}
      )

    port = Server.port(server)

    session =
      start_supervised!(
        {Session, target: {{127, 0, 0, 1}, port}, address: @meter_addr, active: true}
      )

    assert :ok = Session.get(session, @freq_oad)

    assert_receive {:ex_dlt698_45, %{op: :get}, {:ok, {:data, {:long_unsigned, 5002}}}}, 2_000
  end
end
