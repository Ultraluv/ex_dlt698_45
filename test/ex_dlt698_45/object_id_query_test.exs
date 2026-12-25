defmodule ExDlt69845.ObjectIdQueryTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.Frame.Address
  alias ExDlt69845.{ObjectId, Query}

  test "Address.from_string/2 and to_string/1 convert MSB strings and wire bytes" do
    assert {:ok, addr} = Address.from_string("123456789012")

    assert addr == %Address{
             type: :single,
             server: <<0x12, 0x90, 0x78, 0x56, 0x34, 0x12>>,
             logical: 0,
             client: 0
           }

    assert Address.to_string(addr) == "123456789012"

    assert {:ok, %Address{type: :broadcast, server: <<0xAA>>, logical: nil}} =
             Address.from_string("AA")

    assert {:ok, %Address{type: :wildcard}} = Address.from_string("AAAAAAAAAAAA")
    assert {:error, :invalid_address} = Address.from_string("123")
  end

  test "ObjectId looks up, searches, and scales standard DL/T 698.45 OADs with CT/PT" do
    assert {:ok, info} = ObjectId.lookup("20000201")
    assert info.name == "A相电压"
    assert info.unit == "V"
    assert info.scaler == -1

    assert {:ok, freq} = ObjectId.lookup("200F")
    assert freq.name == "电网频率"
    assert_in_delta ObjectId.scale({:long_unsigned, 5000}, freq.scaler), 50.0, 0.0001

    assert_in_delta ObjectId.scale({:double_long_unsigned, 123_456}, -2, multiplier: 20),
                    24_691.2,
                    0.001

    assert_in_delta ObjectId.scale(1500, -3, ct: 20), 30.0, 0.0001

    results = Query.search("电压")
    assert Enum.any?(results, &(&1.oad_hex == "0x20000200"))
  end

  test "Query.pack_get_request/3 builds valid 2017 and 2026 frames" do
    assert {:ok, wire_2017} = Query.pack_get_request("123456789012", "200F0200", version: 2017)
    assert {:ok, %{version: 2017}} = ExDlt69845.decode_frame(wire_2017)

    assert {:ok, wire_2026} =
             Query.pack_get_request("123456789012", "40010200", version: 2026, preamble_count: 4)

    assert <<0xFE, 0xFE, 0xFE, 0xFE, 0x68, _::binary>> = wire_2026
    assert {:ok, %{version: 2026}} = ExDlt69845.decode_frame(wire_2026)
  end
end
