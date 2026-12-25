defmodule ExDlt69845.Link.FragmenterTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.Frame
  alias ExDlt69845.Frame.{Address, Fragment, Management}
  alias ExDlt69845.Link.Fragmenter

  @address %Address{server: <<0x25, 0x94, 0x48, 0x04, 0x23, 0x24>>}

  test "splits and reassembles 2017 frames across 12-bit sequence wraparound" do
    payload = :binary.copy(<<1, 2, 3, 4, 5>>, 5)
    frame = %Frame{version: 2017, control: 0x43, address: @address, payload: payload}

    assert {:ok, [f1, f2, f3]} = Fragmenter.split(frame, 10, start_sequence: 4095)
    assert f1.fragment == %Fragment{type: :first, sequence: 4095}
    assert f2.fragment == %Fragment{type: :middle, sequence: 0}
    assert f3.fragment == %Fragment{type: :last, sequence: 1}

    # Verify every fragment encodes and decodes cleanly on the wire
    decoded =
      for f <- [f1, f2, f3] do
        assert {:ok, wire} = ExDlt69845.encode_frame(f)
        assert {:ok, parsed} = ExDlt69845.decode_frame(wire)
        parsed
      end

    state = Fragmenter.new()
    assert {:continue, 4095, state} = Fragmenter.feed(state, Enum.at(decoded, 0))
    assert {:continue, 0, state} = Fragmenter.feed(state, Enum.at(decoded, 1))
    assert {:duplicate, 0, state} = Fragmenter.feed(state, Enum.at(decoded, 1))
    assert {:complete, ^frame, _state} = Fragmenter.feed(state, Enum.at(decoded, 2))

    assert {:ok, ack} = Fragmenter.ack_frame(frame, 4095)
    assert {:ack, 4095, _} = Fragmenter.feed(state, ack)
  end

  test "splits and reassembles 2026 frames and enforces zero first sequence and memory bounds" do
    payload = :binary.copy(<<0xAA>>, 15)

    frame = %Frame{
      version: 2026,
      control: 0x04,
      management: %Management{sequence: 255},
      address: @address,
      payload: payload
    }

    assert {:error, :invalid_sequence} = Fragmenter.split(frame, 6, start_sequence: 1)
    assert {:ok, [f1, f2, f3]} = Fragmenter.split(frame, 6)
    assert f1.management.sequence == 255
    assert f2.management.sequence == 0
    assert f3.management.sequence == 1

    state = Fragmenter.new()
    assert {:continue, 0, state} = Fragmenter.feed(state, f1)
    assert {:continue, 1, state} = Fragmenter.feed(state, f2)
    assert {:complete, assembled, _} = Fragmenter.feed(state, f3)
    assert assembled.payload == payload
    assert assembled.fragment == nil

    # Exceeds reassembly byte budget
    tight = Fragmenter.new(max_assembled_bytes: 10)
    assert {:continue, 0, tight} = Fragmenter.feed(tight, f1)
    assert {:error, :reassembly_limit_exceeded, _} = Fragmenter.feed(tight, f2)

    # Out-of-order middle fragment
    assert {:error, :unexpected_sequence, _} = Fragmenter.feed(Fragmenter.new(), f2)
  end
end
