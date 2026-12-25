defmodule ExDlt69845.Transport.TCPTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.{Client, Connection, Frame}
  alias ExDlt69845.Frame.Address

  @moduletag :tcp

  @tx Base.decode16!("6817004305259448042324000EFC05010100000200005FDA16")
  @rx Base.decode16!("681A00C30525944804232400B78F8501010000020000030000DCD016")
  @v2026 Base.decode16!("680C004400002A782C7B7DD04016")

  test "2026 GET of the communication address over loopback TCP" do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    on_exit(fn -> :gen_tcp.close(listener) end)
    {:ok, port} = :inet.port(listener)

    tx = Base.decode16!("681B00040001002EF30612345678901200000501014001020000705416")

    rx =
      Base.decode16!(
        "6825000700017FE1A3061234567890120000850101400102000109061234567890120000F87216"
      )

    meter = <<0x12, 0x34, 0x56, 0x78, 0x90, 0x12>>

    peer =
      Task.async(fn ->
        {:ok, socket} = :gen_tcp.accept(listener, 2_000)
        assert {:ok, ^tx} = :gen_tcp.recv(socket, byte_size(tx), 2_000)
        :ok = :gen_tcp.send(socket, rx)
        :ok = :gen_tcp.close(socket)
      end)

    assert {:ok, client} =
             Client.open({{127, 0, 0, 1}, port}, %Address{server: meter}, version: 2026)

    assert {:ok, {:data, {:octet_string, ^meter}}, client} =
             Client.get(client, <<0x40, 1, 2, 0>>, 2_000)

    Client.close(client)
    assert :ok = Task.await(peer)
  end

  test "2017 GET and mixed-version framed reads over loopback TCP" do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    on_exit(fn -> :gen_tcp.close(listener) end)
    {:ok, port} = :inet.port(listener)
    tx = @tx

    peer =
      Task.async(fn ->
        {:ok, socket} = :gen_tcp.accept(listener, 2_000)
        assert {:ok, ^tx} = :gen_tcp.recv(socket, byte_size(tx), 2_000)
        <<a::6-bytes, b::binary>> = @rx
        :ok = :gen_tcp.send(socket, <<0xFE, 0xFE, a::binary>>)
        :ok = :gen_tcp.send(socket, b <> @v2026)
        :ok = :gen_tcp.close(socket)
      end)

    address = %Address{server: <<0x25, 0x94, 0x48, 0x04, 0x23, 0x24>>}
    assert {:ok, client} = Client.open({{127, 0, 0, 1}, port}, address)
    assert {:ok, {:dar, 3}, client} = Client.get(client, <<0, 0, 2, 0>>, 2_000)

    assert {:ok, %Frame{version: 2026, payload: "{}"}, connection} =
             Connection.receive_frame(client.connection, 2_000)

    assert {:error, :closed, _} = Connection.receive_frame(connection, 2_000)
    assert :ok = Task.await(peer)
  end
end
