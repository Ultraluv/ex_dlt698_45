defmodule ExDlt69845.Test.WireTransport do
  @behaviour ExDlt69845.Transport

  @impl true
  def open(peer, _), do: {:ok, peer}

  @impl true
  def write(peer, bytes) do
    send(peer, {:wire_write, bytes})
    :ok
  end

  @impl true
  def read(_peer, timeout) do
    receive do
      {:wire_read, result} -> result
    after
      timeout -> {:error, :timeout}
    end
  end

  @impl true
  def close(peer) do
    send(peer, :wire_closed)
    :ok
  end
end

defmodule ExDlt69845.ClientTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.{Client, Connection, Frame}
  alias ExDlt69845.Frame.Address
  alias ExDlt69845.Test.WireTransport

  @tx Base.decode16!("6817004305259448042324000EFC05010100000200005FDA16")
  @rx Base.decode16!("681A00C30525944804232400B78F8501010000020000030000DCD016")
  @v2026 Base.decode16!("680C004400002A782C7B7DD04016")
  @ead %Address{server: <<0x25, 0x94, 0x48, 0x04, 0x23, 0x24>>}
  @oad <<0, 0, 2, 0>>

  test "checks version, address, PIID and OAD before returning the meter DAR" do
    id = make_ref()
    event = [:ex_dlt698_45, :client, :get]
    :telemetry.attach(id, event, &__MODULE__.observe/4, self())
    on_exit(fn -> :telemetry.detach(id) end)
    {:ok, frame} = ExDlt69845.decode_frame(@rx)

    mismatches =
      for frame <- [
            %{frame | address: %{@ead | client: 1}},
            %{frame | control: 0x43},
            %{frame | payload: dar_payload(2, @oad)},
            %{frame | payload: dar_payload(1, <<0, 1, 2, 0>>)}
          ],
          into: <<>> do
        {:ok, wire} = ExDlt69845.encode_frame(frame)
        wire
      end

    {first, last} = :erlang.split_binary(@rx, 7)
    send(self(), {:wire_read, {:ok, @v2026 <> mismatches <> <<0xFE>> <> first}})
    send(self(), {:wire_read, {:ok, last}})

    {:ok, client} = Client.open(self(), @ead, transport: WireTransport)
    assert {:ok, {:dar, 3}, client} = Client.get(client, @oad)
    assert_received {:wire_write, @tx}
    assert_received {^event, %{skipped_frames: 5}, %{outcome: :dar, dar: 3}}

    payload = <<0x85, 1, 0x42, @oad::binary, 1, 1, 2, 6, 42::32, 15, -1::signed-8, 0, 0>>
    {:ok, second_response} = ExDlt69845.encode_frame(%{frame | payload: payload})
    send(self(), {:wire_read, {:ok, second_response}})

    assert {:ok, {:data, {:array, [{:double_long_unsigned, 42}, {:integer, -1}]}}, client} =
             Client.get(client, @oad)

    assert_received {:wire_write, second_request}

    assert {:ok, %Frame{payload: <<5, 1, 2, @oad::binary, 0>>}} =
             ExDlt69845.decode_frame(second_request)

    client = Client.close(client)
    assert_received :wire_closed
    assert {:error, :closed, _} = Client.get(client, @oad)
  end

  test "a request timeout closes the connection so late replies cannot be reused" do
    {:ok, client} = Client.open(self(), @ead, transport: WireTransport)
    assert {:error, :timeout, client} = Client.get(client, @oad, 10)
    assert_received {:wire_write, @tx}
    assert_received :wire_closed
    assert {:error, :closed, _} = Client.get(client, @oad)
    refute_received {:wire_write, _}
  end

  test "2026 QoS 0 client reads the ordinary and list APDU examples in Annex D" do
    # The APDUs are from D.3.1 and D.3.2. The 2026 frame wrappers were built independently.
    tx_normal = Base.decode16!("681B00040001002EF30612345678901200000501014001020000705416")

    rx_normal =
      Base.decode16!(
        "6825000700017FE1A3061234567890120000850101400102000109061234567890120000F87216"
      )

    tx_list =
      Base.decode16!("68200004000101520806123456789012000005020202200002002001020000944216")

    rx_list =
      Base.decode16!(
        "683F000700018027C7061234567890120000850202022000020001010312096D12096D12096D2001020001010305000003E805000003E805000003E8000042D316"
      )

    meter = <<0x12, 0x34, 0x56, 0x78, 0x90, 0x12>>
    voltage = <<0x20, 0, 2, 0>>
    current = <<0x20, 1, 2, 0>>

    assert {:ok, client} =
             Client.open(self(), %Address{server: meter}, transport: WireTransport, version: 2026)

    send(self(), {:wire_read, {:ok, rx_normal}})
    assert {:ok, {:data, {:octet_string, ^meter}}, client} = Client.get(client, <<0x40, 1, 2, 0>>)
    assert_received {:wire_write, ^tx_normal}

    send(self(), {:wire_read, {:ok, rx_list}})

    assert {:ok,
            {:list,
             [{^voltage, {:data, {:array, voltages}}}, {^current, {:data, {:array, currents}}}]},
            client} =
             Client.get_list(client, [voltage, current])

    assert_received {:wire_write, ^tx_list}
    assert voltages == List.duplicate({:long_unsigned, 2413}, 3)
    assert currents == List.duplicate({:double_long, 1000}, 3)
    Client.close(client)
  end

  test "a raw framed connection preserves a partial frame after timeout" do
    {:ok, connection} = Connection.open(self(), transport: WireTransport)
    {first, last} = :erlang.split_binary(@v2026, 6)
    send(self(), {:wire_read, {:ok, first}})
    send(self(), {:wire_read, {:error, :timeout}})
    assert {:error, :timeout, connection} = Connection.receive_frame(connection)
    send(self(), {:wire_read, {:ok, last <> @rx}})
    assert {:ok, %Frame{version: 2026}, connection} = Connection.receive_frame(connection)
    assert {:ok, %Frame{version: 2017}, connection} = Connection.receive_frame(connection)
    Connection.close(connection)
  end

  test "2026 returns optional response fields and keeps a matched remote error distinct" do
    alias Frame.Management
    timestamp = <<2026::16, 12, 26, 3, 2, 1>>
    report_oad = <<0x20, 0, 2, 0>>
    response = %Frame{version: 2026, control: 7, management: %Management{}, address: @ead}

    payload =
      <<0x85, 1, 1, @oad::binary, 1, 17, 8, 1, 1, 1, report_oad::binary, 0, 3, 1,
        timestamp::binary, 0, 3::16>>

    {:ok, first} = ExDlt69845.encode_frame(%{response | payload: payload})
    {:ok, error} = ExDlt69845.encode_frame(%{response | payload: <<0xEE, 2, 2, 0, 0>>})

    {:ok, client} = Client.open(self(), @ead, transport: WireTransport, version: 2026)
    send(self(), {:wire_read, {:ok, first}})
    assert {:ok, {:data, {:unsigned, 8}}, client} = Client.get(client, @oad)

    assert %{
             follow_report: [{^report_oad, {:dar, 3}}],
             time_tag: %{sent_at: ^timestamp, delay: {0, 3}}
           } =
             Client.last_response(client)

    send(self(), {:wire_read, {:ok, error}})
    assert {:error, {:remote_error, 2}, client} = Client.get(client, @oad)
    refute_received :wire_closed
    Client.close(client)
  end

  test "supports wildcard address requests and matches single-address responses" do
    wildcard = %Address{type: :wildcard, server: <<0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA>>}
    {:ok, client} = Client.open(self(), wildcard, transport: WireTransport)
    send(self(), {:wire_read, {:ok, @rx}})

    assert {:ok, {:dar, 3}, client} = Client.get(client, @oad)
    assert_received {:wire_write, wire}
    assert {:ok, %Frame{address: ^wildcard}} = ExDlt69845.decode_frame(wire)
    Client.close(client)
  end

  test "supports connect, set, action, release, and link exchanges on Client" do
    {:ok, client} = Client.open(self(), @ead, transport: WireTransport)
    base = %Frame{version: 2017, control: 0xC3, address: @ead}

    connect_resp =
      Base.decode16!(
        "8201544F5053303130323136303733313031303231363037333100000000000000000010FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF040004000104000000006400000000"
      )

    {:ok, connect_wire} = ExDlt69845.encode_frame(%{base | payload: connect_resp})
    send(self(), {:wire_read, {:ok, connect_wire}})
    assert {:ok, {:connect, %{result: 0}}, client} = Client.connect(client)
    assert_received {:wire_write, _}

    clock_oad = Base.decode16!("40000200")

    {:ok, set_wire} =
      ExDlt69845.encode_frame(%{base | payload: Base.decode16!("86010240000200000000")})

    send(self(), {:wire_read, {:ok, set_wire}})

    assert {:ok, {:dar, 0}, client} =
             Client.set(client, clock_oad, {:date_time_s, Base.decode16!("07E00114101B0B")})

    assert_received {:wire_write, _}

    omd = Base.decode16!("00100100")

    {:ok, action_wire} =
      ExDlt69845.encode_frame(%{base | payload: Base.decode16!("8701030010010000000000")})

    send(self(), {:wire_read, {:ok, action_wire}})
    assert {:ok, {:action, 0, nil}, client} = Client.action(client, omd, {:integer, 0})
    assert_received {:wire_write, _}

    {:ok, release_wire} =
      ExDlt69845.encode_frame(%{base | payload: Base.decode16!("8304000000")})

    send(self(), {:wire_read, {:ok, release_wire}})
    assert {:ok, {:release, 0}, client} = Client.release(client)
    assert_received {:wire_write, _}

    link_resp =
      Base.decode16!("81058007E0051304080500008907E0051304080501025F07E005130408050202DA")

    {:ok, link_wire} =
      ExDlt69845.encode_frame(%{base | control: 0xC1, payload: link_resp})

    send(self(), {:wire_read, {:ok, link_wire}})

    assert {:ok, {:link, %{clock_trusted?: true, result: 0}}, client} =
             Client.link_request(client, :login, 180, Base.decode16!("07E005130408050000A4"))

    assert_received {:wire_write, link_req_wire}
    assert {:ok, %Frame{control: 0x41}} = ExDlt69845.decode_frame(link_req_wire)
    Client.close(client)
  end

  test "rejects malformed list requests without closing and decodes record FollowReport" do
    {:ok, client} = Client.open(self(), @ead, transport: WireTransport)
    assert {:error, :invalid_request, client} = Client.set_list(client, [:bad])
    assert {:error, :invalid_request, client} = Client.action_list(client, [])
    refute_received :wire_closed

    rec_oad = Base.decode16!("50040200")
    col_oad = Base.decode16!("20210200")

    record_report =
      <<0x85, 1, 1, @oad::binary, 0, 3, 1, 2, 1, rec_oad::binary, 1, 0, col_oad::binary, 1, 1, 17,
        9, 0>>

    {:ok, wire} =
      ExDlt69845.encode_frame(%Frame{
        version: 2017,
        control: 0xC3,
        address: @ead,
        payload: record_report
      })

    send(self(), {:wire_read, {:ok, wire}})
    assert {:ok, {:dar, 3}, client} = Client.get(client, @oad)

    assert %{
             follow_report:
               {:records,
                [%{oad: ^rec_oad, rcsd: [{:oad, ^col_oad}], result: {:rows, [[{:unsigned, 9}]]}}]},
             time_tag: nil
           } = Client.last_response(client)

    Client.close(client)
  end

  test "supports get_record, get_next, and get_md5 on Client" do
    {:ok, client} = Client.open(self(), @ead, transport: WireTransport)
    base = %Frame{version: 2017, control: 0xC3, address: @ead}
    rec_oad = Base.decode16!("50040200")
    col_oad = Base.decode16!("20210200")

    rec_resp = <<0x85, 3, 1, rec_oad::binary, 1, 0, col_oad::binary, 1, 1, 17, 5, 0, 0>>
    {:ok, rec_wire} = ExDlt69845.encode_frame(%{base | payload: rec_resp})
    send(self(), {:wire_read, {:ok, rec_wire}})

    assert {:ok,
            {:record,
             %{oad: ^rec_oad, rcsd: [{:oad, ^col_oad}], result: {:rows, [[{:unsigned, 5}]]}}},
            client} = Client.get_record(client, rec_oad, {:selector9, 1}, [{:oad, col_oad}])

    assert_received {:wire_write, _}

    next_resp = <<0x85, 5, 2, 1, 0, 1, 0, 0, 0, 0>>
    {:ok, next_wire} = ExDlt69845.encode_frame(%{base | payload: next_resp})
    send(self(), {:wire_read, {:ok, next_wire}})

    assert {:ok, {:next, %{last?: true, block: 1, result: {:dar, 0}}}, client} =
             Client.get_next(client, 1)

    assert_received {:wire_write, _}

    digest = :binary.copy(<<0x11>>, 16)
    md5_resp = <<0x85, 6, 3, @oad::binary, 1, 16, digest::binary, 0, 0>>
    {:ok, md5_wire} = ExDlt69845.encode_frame(%{base | payload: md5_resp})
    send(self(), {:wire_read, {:ok, md5_wire}})
    assert {:ok, {:md5, ^digest}, client} = Client.get_md5(client, @oad)
    assert_received {:wire_write, _}
    Client.close(client)
  end

  defp dar_payload(piid, oad), do: <<0x85, 1, piid, oad::binary, 0, 3, 0, 0>>

  def observe(event, measurements, metadata, pid) do
    if pid == self(), do: send(pid, {event, measurements, metadata})
  end
end
