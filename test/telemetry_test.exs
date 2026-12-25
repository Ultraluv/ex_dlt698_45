defmodule ExDlt69845.TelemetryTest do
  use ExUnit.Case, async: true

  alias ExDlt69845, as: DLT
  alias ExDlt69845.Frame
  alias ExDlt69845.Frame.Management

  @encode [:ex_dlt698_45, :frame, :encode]
  @decode [:ex_dlt698_45, :frame, :decode]

  test "emits one event per call, with sizes, outcome, and no frame content" do
    id = make_ref()
    :ok = :telemetry.attach_many(id, [@encode, @decode], &__MODULE__.handle_event/4, self())
    on_exit(fn -> :telemetry.detach(id) end)

    frame = %Frame{version: 2026, control: 4, management: %Management{}, payload: <<1>>}
    assert {:ok, wire} = DLT.encode_frame(frame)
    size = byte_size(wire)

    assert_receive {@encode, %{count: 1, byte_size: ^size, duration: encode_duration}, metadata}
    assert encode_duration >= 0
    assert metadata == %{version: 2026, result: :ok, reason: nil}

    assert {:ok, ^frame} = DLT.decode_frame(<<0xFE, wire::binary>>)
    preamble_size = size + 1
    assert_receive {@decode, %{count: 1, byte_size: ^preamble_size}, ^metadata}

    assert {:error, :incomplete_frame} = DLT.decode_frame(<<0x68, 0x0B, 0, 4>>)

    assert_receive {@decode, %{byte_size: 4},
                    %{version: 2026, result: :error, reason: :incomplete_frame}}

    assert {:error, :invalid_frame} = DLT.encode_frame(nil)

    assert_receive {@encode, %{byte_size: 0},
                    %{version: nil, result: :error, reason: :invalid_frame}}

    refute_received {@encode, _, _}
    refute_received {@decode, _, _}
  end

  test "supports on-demand redacted raw_frame capture and telemetry_context merging" do
    alias ExDlt69845.Telemetry

    id = make_ref()
    event = [:ex_dlt698_45, :raw_frame]
    :telemetry.attach(id, event, &__MODULE__.handle_event/4, self())

    on_exit(fn ->
      :telemetry.detach(id)
      Telemetry.set_raw_frame(false)
      Telemetry.set_raw_frame_owner(nil)
    end)

    get_wire = Base.decode16!("6817004305259448042324000EFC05010100000200005FDA16")

    {:ok, set_wire} =
      DLT.encode_frame(%Frame{
        version: 2017,
        control: 0x43,
        address: %Frame.Address{server: <<1, 2, 3, 4, 5, 6>>},
        payload: Base.decode16!("060102400002001C07E00114101B0B00")
      })

    # Off by default
    Telemetry.raw_frame(:tx, :tcp, get_wire, %{site: "sub-1"})
    refute_received {^event, _, _}

    # Enabled via owner process
    Telemetry.set_raw_frame_owner(self())
    Telemetry.raw_frame(:tx, :tcp, get_wire, %{site: "sub-1", direction: :ignored})

    assert_receive {^event, %{byte_size: _},
                    %{direction: :tx, site: "sub-1", bytes: ^get_wire, redacted?: false}}

    # Write/credential frames are automatically redacted
    Telemetry.raw_frame(:tx, :tcp, set_wire, %{site: "sub-1"})

    assert_receive {^event, %{byte_size: _},
                    %{direction: :tx, site: "sub-1", bytes: :redacted, redacted?: true}}
  end

  def handle_event(event, measurements, metadata, pid) do
    if pid == self(), do: send(pid, {event, measurements, metadata})
  end
end
