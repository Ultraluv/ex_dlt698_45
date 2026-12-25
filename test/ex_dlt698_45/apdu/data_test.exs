defmodule ExDlt69845.APDU.DataTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.APDU.Data

  test "encodes standard sized data with exact tags, widths, and endianness" do
    values = [
      {nil, <<0>>},
      {true, <<3, 1>>},
      {{:long_unsigned, 2413}, <<18, 0x09, 0x6D>>},
      {{:integer, -128}, <<15, 0x80>>},
      {{:double_long, -1}, <<5, 0xFFFFFFFF::32>>},
      {{:octet_string, <<0x12, 0x34, 0x56, 0x78, 0x90, 0x12>>},
       <<9, 6, 0x12, 0x34, 0x56, 0x78, 0x90, 0x12>>},
      {{:bit_string, {3, <<0xA0>>}}, <<4, 3, 0xA0>>},
      {{:float32, 1.5}, <<23, 0x3FC00000::32>>},
      {{:float64_bits, 0x7FF8000000000001}, <<24, 0x7FF8000000000001::64>>},
      {{:ti, {1, 60}}, <<84, 1, 0, 60>>},
      {{:tsa, <<0, 1>>}, <<85, 2, 0, 1>>},
      {{:scaler_unit, {-2, 30}}, <<89, 0xFE, 30>>},
      {{:region, {0, {:unsigned, 1}, {:unsigned, 8}}}, <<88, 0, 17, 1, 17, 8>>},
      {{:road, {<<0, 0, 2, 0>>, [<<0x20, 0, 2, 0>>]}}, <<82, 0, 0, 2, 0, 1, 0x20, 0, 2, 0>>},
      {{:vqds, {{:unsigned, 55}, 0x11}}, <<97, 17, 55, 0x11>>},
      {{:structure, [true, {:array, [nil, {:unsigned, 255}]}]}, <<2, 2, 3, 1, 1, 2, 0, 17, 255>>}
    ]

    for {value, bytes} <- values do
      assert Data.encode(value) == {:ok, bytes}
      assert Data.decode(bytes) == {:ok, value, <<>>}
    end

    assert Data.encode({:integer, -129}) == {:error, :invalid_data}
    assert Data.encode({:long_unsigned, -1}) == {:error, :invalid_data}
    assert Data.encode({:bit_string, {3, <<0xA1>>}}) == {:error, :invalid_data}
  end

  test "A-XDR byte strings preserve the trailing bytes and validate text encodings" do
    text = "电表"
    assert {:ok, {:utf8_string, ^text}, <<1>>} = Data.decode(<<12, 6, text::binary, 1>>)
    assert {:ok, {:visible_string, "ABC "}, <<>>} = Data.decode(<<10, 4, "ABC ">>)
    large = :binary.copy(<<0xFF>>, 128)
    assert {:ok, {:octet_string, ^large}, <<0>>} = Data.decode(<<9, 0x81, 128, large::binary, 0>>)
    assert {:error, :invalid_data} = Data.decode(<<12, 1, 0xFF>>)
    assert {:error, :invalid_data} = Data.decode(<<10, 1, 0x1F>>)
    assert {:error, :invalid_data} = Data.decode(<<9, 0x81, 1, 0>>)
    assert {:error, :invalid_data} = Data.decode(<<9, 2, 0>>)
  end

  test "decodes fixed-width data and preserves raw IEEE nonfinite values" do
    assert {:ok, {:bit_string, {3, <<0xA0>>}}, <<0>>} = Data.decode(<<4, 3, 0xA0, 0>>)
    assert {:ok, {:bit_string, {0, <<>>}}, <<>>} = Data.decode(<<4, 0>>)
    assert {:error, :invalid_data} = Data.decode(<<4, 3, 0xA1>>)
    assert {:ok, {:float32, 1.5}, <<>>} = Data.decode(<<23, 0x3FC00000::32>>)

    assert {:ok, {:float64_bits, 0x7FF8000000000001}, <<>>} =
             Data.decode(<<24, 0x7FF8000000000001::64>>)

    timestamp = <<2026::16, 12, 26, 1, 2, 3>>
    assert {:ok, {:date_time_s, ^timestamp}, <<1>>} = Data.decode(<<28, timestamp::binary, 1>>)
    assert {:ok, {:oad, <<0x40, 1, 2, 0>>}, <<>>} = Data.decode(<<81, 0x40, 1, 2, 0>>)
  end

  test "enforces nesting depth limit, TSA bounds, MAC/RN, and unknown tags" do
    nested = Enum.reduce(1..33, nil, fn _, acc -> {:array, [acc]} end)
    assert Data.encode(nested) == {:error, :data_depth_limit}

    nested_wire = :binary.copy(<<1, 1>>, 33) <> <<0>>
    assert Data.decode(nested_wire) == {:error, :data_depth_limit}

    assert Data.decode(<<99, 0>>) == {:error, :unsupported_data_type}
    assert Data.encode({:tsa, <<1>>}) == {:error, :invalid_data}
    assert Data.encode({:tsa, :binary.copy(<<1>>, 18)}) == {:error, :invalid_data}
    assert {:ok, <<86, 4, 1, 2, 3, 4>>} = Data.encode({:mac, <<1, 2, 3, 4>>})
    assert {:ok, {:mac, <<1, 2, 3, 4>>}, <<>>} = Data.decode(<<86, 4, 1, 2, 3, 4>>)
    assert {:ok, <<87, 2, 0xAA, 0xBB>>} = Data.encode({:rn, <<0xAA, 0xBB>>})
    assert {:ok, {:rn, <<0xAA, 0xBB>>}, <<>>} = Data.decode(<<87, 2, 0xAA, 0xBB>>)
  end
end
