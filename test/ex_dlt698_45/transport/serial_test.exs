defmodule ExDlt69845.Transport.SerialTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.Client
  alias ExDlt69845.Frame.Address
  alias ExDlt69845.Transport.Serial

  defmodule MockUART do
    @behaviour ExDlt69845.Transport

    @impl true
    def open(peer, _opts), do: {:ok, peer}

    @impl true
    def write(peer, bytes) do
      send(peer, {:uart_write, bytes})
      :ok
    end

    @impl true
    def read(_peer, timeout) do
      receive do
        {:uart_read, result} -> result
      after
        timeout -> {:error, :timeout}
      end
    end

    @impl true
    def close(peer) do
      send(peer, :uart_closed)
      :ok
    end
  end

  @tx Base.decode16!("6817004305259448042324000EFC05010100000200005FDA16")
  @rx Base.decode16!("681A00C30525944804232400B78F8501010000020000030000DCD016")

  test "prepends four 0xFE bytes and runs RS-485 direction hooks around writes" do
    parent = self()
    address = %Address{server: <<0x25, 0x94, 0x48, 0x04, 0x23, 0x24>>}

    {:ok, client} =
      Client.open(parent, address,
        transport: Serial,
        transport_options: [
          driver: MockUART,
          before_write: fn _ ->
            send(parent, :rs485_tx)
            :ok
          end,
          after_write: fn _ ->
            send(parent, :rs485_rx)
            :ok
          end
        ]
      )

    send(parent, {:uart_read, {:ok, <<0xFE, 0xFE, 0xFE, 0xFE, @rx::binary>>}})
    assert {:ok, {:dar, 3}, client} = Client.get(client, <<0, 0, 2, 0>>)

    assert_received :rs485_tx
    expected_wire = <<0xFE, 0xFE, 0xFE, 0xFE, @tx::binary>>
    assert_received {:uart_write, ^expected_wire}
    assert_received :rs485_rx

    Client.close(client)
    assert_received :uart_closed
  end

  test "rejects invalid serial options" do
    assert {:error, :invalid_serial_options} = Serial.open("/dev/ttyS0", [])

    assert {:error, :invalid_serial_options} =
             Serial.open("/dev/ttyS0", driver: MockUART, preamble: 123)
  end
end
