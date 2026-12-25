defmodule ExDlt69845.Codec.CRC do
  @moduledoc false
  import Bitwise

  # Reflected polynomial 0x1021, initial and final XOR 0xFFFF.
  @table 0..255
         |> Enum.map(fn byte ->
           Enum.reduce(1..8, byte, fn _, crc ->
             bxor(crc >>> 1, if((crc &&& 1) == 1, do: 0x8408, else: 0))
           end)
         end)
         |> List.to_tuple()

  def checksum(binary), do: bxor(update(binary, 0xFFFF), 0xFFFF)

  defp update(<<>>, crc), do: crc

  defp update(<<byte, rest::binary>>, crc) do
    update(rest, bxor(crc >>> 8, elem(@table, bxor(crc, byte) &&& 0xFF)))
  end
end
