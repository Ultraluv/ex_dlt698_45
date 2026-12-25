defmodule ExDlt69845.VirtualBusTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.{Client, Connection, Frame, VirtualBus}
  alias ExDlt69845.Frame.Address
  alias ExDlt69845.Transport.Virtual

  test "VirtualBus connects client and simulated meter in memory with automatic peer cleanup" do
    {:ok, bus} = VirtualBus.start_link(name: :"bus_#{System.unique_integer([:positive])}")
    on_exit(fn -> if Process.alive?(bus), do: GenServer.stop(bus) end)

    {:ok, addr} = Address.from_string("123456789012")
    oad = <<0x20, 0x0F, 0x02, 0x00>>

    parent = self()

    meter =
      Task.async(fn ->
        {:ok, conn} = Connection.open(bus, transport: Virtual)
        send(parent, :meter_ready)
        {:ok, req, conn} = Connection.receive_frame(conn, 2_000)

        resp = %Frame{
          version: 2017,
          control: 0xC3,
          address: addr,
          payload: <<0x85, 1, 1, oad::binary, 1, 18, 5000::16, 0, 0>>
        }

        :ok = Connection.send_frame(conn, resp)
        Connection.close(conn)
        req.payload
      end)

    assert_receive :meter_ready, 1_000
    assert length(VirtualBus.peers(bus)) == 1

    {:ok, client} = Client.open(bus, addr, transport: Virtual)
    assert {:ok, {:data, {:long_unsigned, 5000}}, client} = Client.get(client, oad, 2_000)
    Client.close(client)

    assert <<5, 1, 1, ^oad::binary, 0>> = Task.await(meter)
    Process.sleep(10)
    assert VirtualBus.peers(bus) == []
  end
end
