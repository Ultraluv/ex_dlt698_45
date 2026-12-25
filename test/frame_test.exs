defmodule ExDlt69845.FrameTest do
  use ExUnit.Case, async: true

  alias ExDlt69845, as: DLT
  alias ExDlt69845.Frame
  alias ExDlt69845.Frame.{Address, Fragment, Management}

  @tx "6817004305259448042324000EFC05010100000200005FDA16"
  @rx "681A00C30525944804232400B78F8501010000020000030000DCD016"

  test "2017 captures round trip byte for byte, excluding the serial preamble" do
    for {wire, control, pdu, preamble} <- [
          {@tx, 0x43, "0501010000020000", <<>>},
          {@rx, 0xC3, "8501010000020000030000", <<0xFE, 0xFE, 0xFE, 0xFE>>}
        ] do
      binary = Base.decode16!(wire)

      frame = %Frame{
        version: 2017,
        control: control,
        address: %Address{server: Base.decode16!("259448042324")},
        payload: Base.decode16!(pdu)
      }

      assert DLT.decode_frame(preamble <> binary) == {:ok, frame}
      assert DLT.encode_frame(frame) == {:ok, binary}
    end
  end

  test "2017 scrambling includes the link fragment header" do
    binary = Base.decode16!("6811006B1525944804232400F2DA36B3BC9916")

    frame = %Frame{
      version: 2017,
      control: 0x6B,
      address: %Address{server: Base.decode16!("259448042324"), logical: 1},
      fragment: %Fragment{type: :ack, sequence: 3}
    }

    assert DLT.encode_frame(frame) == {:ok, binary}
    assert DLT.decode_frame(binary) == {:ok, frame}
    assert DLT.encode_frame(%{frame | payload: <<0>>}) == {:error, :invalid_fragment}
    assert DLT.encode_frame(%{frame | fragment: nil}) == {:error, :invalid_fragment}
  end

  test "2026 JSON frame can omit all options" do
    binary = Base.decode16!("680C004400002A782C7B7DD04016")

    frame = %Frame{
      version: 2026,
      control: 0x44,
      management: %Management{sequence: 42},
      payload: "{}"
    }

    assert DLT.decode_frame(binary) == {:ok, frame}
    assert DLT.encode_frame(frame) == {:ok, binary}
  end

  test "2026 frame carries address, fragment and topic in flag order before the payload" do
    # Fixed vector calculated independently with a bitwise CRC.
    binary =
      Base.decode16!(
        "6824002C9107007EAC733558C7D83356F434A69CA798625E62949557625633319B4933552A16"
      )

    frame = %Frame{
      version: 2026,
      control: 0x2C,
      management: %Management{qos: 2, priority: 1, sequence: 126, option_flag_bytes: 2},
      address: %Address{server: <<0x25, 0x94>>, logical: 165, client: 0},
      fragment: %Fragment{type: :middle, sequence: 0x123},
      pubsub: {:subscribe, "site/+/ab$/#"},
      payload: <<0xFE, 0x68, 0x16, 0>>
    }

    assert DLT.encode_frame(frame) == {:ok, binary}
    assert DLT.decode_frame(binary) == {:ok, frame}
  end

  test "2026 broadcast is represented by one address byte" do
    binary = Base.decode16!("680D00040001FF1CA6C0AA00629716")

    frame = %Frame{
      version: 2026,
      control: 4,
      management: %Management{sequence: 255},
      address: %Address{type: :broadcast, server: <<0xAA>>, logical: nil}
    }

    assert DLT.decode_frame(binary) == {:ok, frame}
    assert DLT.encode_frame(frame) == {:ok, binary}
  end

  test "2026 rejects nondecimal wildcard nibbles and nonzero first fragment sequences" do
    frame = %Frame{version: 2026, control: 4, management: %Management{}}
    address = %Address{type: :wildcard, server: <<0x1A, 0x2F>>}

    assert {:ok, encoded} = DLT.encode_frame(%{frame | address: address})
    assert {:ok, %Frame{address: ^address}} = DLT.decode_frame(encoded)

    for server <- [<<0xBC>>, <<0x1F, 0x23>>, <<0xF1>>, <<>>] do
      assert {:error, :invalid_address} =
               DLT.encode_frame(%{frame | address: %{address | server: server}})
    end

    invalid_address = Base.decode16!("680E000400010019A541BC000062D216")
    assert {:error, :invalid_address} = DLT.decode_frame(invalid_address)

    fragment = %Fragment{type: :first, sequence: 3}
    assert {:error, :invalid_fragment} = DLT.encode_frame(%{frame | fragment: fragment})

    invalid_fragment = Base.decode16!("680D00040002000C830300019A3116")
    assert {:error, :invalid_fragment} = DLT.decode_frame(invalid_fragment)
  end

  test "2026 preserves the kilobyte unit on a frame of exactly 1024 + 2 bytes" do
    frame = %Frame{
      version: 2026,
      control: 4,
      management: %Management{},
      length_unit: :kilobytes,
      payload: :binary.copy(<<1>>, 1014)
    }

    assert {:ok, <<0x68, 0x01, 0x40, 4, _::binary>> = wire} = DLT.encode_frame(frame)
    assert byte_size(wire) == 1026
    assert DLT.decode_frame(wire) == {:ok, frame}
    assert DLT.encode_frame(%{frame | payload: <<1>>}) == {:error, :invalid_length}
    assert DLT.decode_frame(<<0x68, 1, 0x40, 0x43>>) == {:error, :invalid_length}
  end

  test "2026 supports the maximum flag width and UTF-8 topics with levels" do
    frame = %Frame{
      version: 2026,
      control: 7,
      management: %Management{option_flag_bytes: 16},
      pubsub: {:publish, "台区/电表"}
    }

    assert {:ok, wire} = DLT.encode_frame(frame)
    assert DLT.decode_frame(wire) == {:ok, frame}

    for pubsub <- [
          {:publish, "a/+"},
          {:publish, <<255>>},
          {:subscribe, "$a"},
          {:subscribe, "a+b"},
          {:subscribe, "a\0b"}
        ] do
      assert DLT.encode_frame(%{frame | pubsub: pubsub}) == {:error, :invalid_topic}
    end
  end

  test "detects truncated frames, invalid markers and CRC failures" do
    wire = Base.decode16!(@tx)
    assert DLT.decode_frame(<<0, wire::binary>>) == {:error, :invalid_start}

    for size <- 0..(byte_size(wire) - 1) do
      assert DLT.decode_frame(binary_part(wire, 0, size)) == {:error, :incomplete_frame}
    end

    assert DLT.decode_frame(replace_byte(wire, 24, 0x15)) == {:error, :invalid_end}
    assert DLT.decode_frame(wire <> wire) == {:error, :trailing_data}
    assert DLT.decode_frame(replace_byte(wire, 12, 0x0F)) == {:error, :checksum_header}
    assert DLT.decode_frame(replace_byte(wire, 14, 0x06)) == {:error, :checksum_frame}
    assert DLT.decode_frame(replace_byte(wire, 4, 0x0F)) == {:error, :invalid_header_length}
  end

  test "rejects reserved management flags even with valid HCS and FCS" do
    for hex <- ["680A00040008FFD56D470F16", "680B0004010001FFF9DD470F16"] do
      assert DLT.decode_frame(Base.decode16!(hex)) == {:error, :unsupported_frame_option}
    end
  end

  test "rejects version and control mismatches and invalid management fields" do
    frame = %Frame{version: 2026, control: 4, management: %Management{}}
    assert DLT.encode_frame(%{frame | control: 0x43}) == {:error, :invalid_control}
    assert DLT.encode_frame(%{frame | control: 0x64}) == {:error, :invalid_control}

    assert DLT.encode_frame(%{frame | management: %Management{qos: 3}}) ==
             {:error, :invalid_management}

    assert DLT.encode_frame(%{frame | management: nil}) == {:error, :invalid_management}
  end

  test "matches independent 2017 GET frame specification vector" do
    wire = Base.decode16!("68170043050709190516200015600501014001020000C60716")

    frame = %Frame{
      version: 2017,
      control: 0x43,
      address: %Address{server: Base.decode16!("070919051620")},
      payload: Base.decode16!("0501014001020000")
    }

    assert DLT.decode_frame(wire) == {:ok, frame}
    assert DLT.encode_frame(frame) == {:ok, wire}
  end

  defp replace_byte(binary, offset, byte) do
    {prefix, <<_, tail::binary>>} = :erlang.split_binary(binary, offset)
    <<prefix::binary, byte, tail::binary>>
  end
end
