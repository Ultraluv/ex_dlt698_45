defmodule ExDlt69845.SerialResilienceTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.{Client, Frame, Framer, VirtualBus}
  alias ExDlt69845.Frame.Address
  alias ExDlt69845.Transport.Virtual

  @addr %Address{server: <<0x25, 0x94, 0x48, 0x04, 0x23, 0x24>>}
  @oad <<0x00, 0x00, 0x02, 0x00>>

  test "Framer.frame_timeout/1 rescues a valid frame trailing behind a stalled partial frame" do
    id = make_ref()
    event = [:ex_dlt698_45, :framer, :discard]
    :telemetry.attach(id, event, &__MODULE__.collect/4, self())
    on_exit(fn -> :telemetry.detach(id) end)

    valid = Base.decode16!("681A00C30525944804232400B78F8501010000020000030000DCD016")

    # A valid header declaring a large frame (length 200) whose body got cut off mid-air,
    # immediately followed by a real valid frame.
    {:ok, large_frame} =
      ExDlt69845.encode_frame(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: :binary.copy(<<0x55>>, 100)
      })

    stalled_prefix = binary_part(large_frame, 0, 20)

    # Feeding stalled_prefix + valid keeps everything buffered because 20 + 28 < 116
    {[], framer} = Framer.feed(Framer.new(), stalled_prefix <> valid)

    # On frame_timeout, the stalled head is dropped and the trailing valid frame is rescued
    assert {[%Frame{version: 2017, control: 0xC3}], framer} = Framer.frame_timeout(framer)
    assert {[], _} = Framer.frame_timeout(framer)

    assert_receive {^event, %{resync_dropped_bytes: dropped}, %{trigger: :frame_timeout}}
    assert dropped >= 1
  end

  test "serial/virtual client survives timeout without closing, flushes stale replies, and advances PIID" do
    {:ok, bus} =
      VirtualBus.start_link(name: :"resilience_bus_#{System.unique_integer([:positive])}")

    on_exit(fn -> if Process.alive?(bus), do: GenServer.stop(bus) end)

    {:ok, client} = Client.open(bus, @addr, transport: Virtual)

    # 1. First request times out (no reply) -> connection stays OPEN and PIID advances 1 -> 2
    assert {:error, :timeout, client} = Client.get(client, @oad, 20)

    # 2. A late reply for PIID=1 arrives after timeout, plus leading/trailing noise
    {:ok, late_piid1} =
      ExDlt69845.encode_frame(%Frame{
        version: 2017,
        control: 0xC3,
        address: @addr,
        payload: <<0x85, 1, 1, @oad::binary, 1, 17, 11, 0, 0>>
      })

    VirtualBus.broadcast(bus, self(), <<0xAA, 0x55, late_piid1::binary, 0xFF, 0x00>>)
    Process.sleep(10)

    # 3. Second request (PIID=2) flushes the stale PIID=1 frame before sending, then receives
    #    leading noise + RS-485 echo (direction mismatch) + another meter's frame (address mismatch)
    #    + another late PIID=1 reply (payload mismatch) + the real PIID=2 reply + trailing noise.
    parent = self()

    responder =
      Task.async(fn ->
        :ok = VirtualBus.attach(bus, self())
        send(parent, :responder_ready)

        receive do
          {:virtual_bus_data, ^bus, _sender, req_wire} ->
            {:ok, other_meter} =
              ExDlt69845.encode_frame(%Frame{
                version: 2017,
                control: 0xC3,
                address: %{@addr | client: 9},
                payload: <<0x85, 1, 2, @oad::binary, 1, 17, 99, 0, 0>>
              })

            {:ok, real_piid2} =
              ExDlt69845.encode_frame(%Frame{
                version: 2017,
                control: 0xC3,
                address: @addr,
                payload: <<0x85, 1, 2, @oad::binary, 1, 17, 22, 0, 0>>
              })

            # Send noisy stream: noise + echo + other_meter + late_piid1 + real_piid2 + trailing noise
            noisy =
              <<0x00, 0x99>> <>
                req_wire <>
                <<0xFE, 0xFE>> <>
                other_meter <>
                late_piid1 <>
                real_piid2 <>
                <<0xDE, 0xAD>>

            VirtualBus.broadcast(bus, self(), noisy)
        after
          1_000 -> flunk("did not receive second request")
        end

        VirtualBus.detach(bus, self())
      end)

    assert_receive :responder_ready, 1_000

    id = make_ref()
    event = [:ex_dlt698_45, :client, :get]
    :telemetry.attach(id, event, &__MODULE__.collect/4, self())
    on_exit(fn -> :telemetry.detach(id) end)

    assert {:ok, {:data, {:unsigned, 22}}, client} = Client.get(client, @oad, 1_000)

    assert_receive {^event, %{skipped_frames: 3},
                    %{
                      outcome: :data,
                      skipped_reasons: %{version: 0, direction: 1, address: 1, payload: 1}
                    }}

    Task.await(responder)
    Client.close(client)
  end

  def collect(event, measurements, metadata, pid) do
    if pid == self(), do: send(pid, {event, measurements, metadata})
  end
end
