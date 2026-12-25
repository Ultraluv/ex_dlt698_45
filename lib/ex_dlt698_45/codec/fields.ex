defmodule ExDlt69845.Codec.Fields do
  @moduledoc false
  alias ExDlt69845.Frame.{Address, Fragment}

  @address_types [:single, :wildcard, :group, :broadcast]
  @fragment_types [:first, :last, :ack, :middle]

  def encode_address(
        %Address{type: type, server: server, logical: logical, client: client},
        version
      )
      when type in @address_types and is_binary(server) and client in 0..255 do
    with {:ok, logical_bits, bytes} <- server_address(version, type, server, logical) do
      type_bits = Enum.find_index(@address_types, &(&1 == type))
      {:ok, <<type_bits::2, logical_bits::2, byte_size(bytes) - 1::4, bytes::binary, client>>}
    end
  end

  def encode_address(_, _), do: {:error, :invalid_address}

  def decode_address(
        <<type_bits::2, bits::2, length::4, bytes::binary-size(length + 1), client,
          rest::binary>>,
        version
      ) do
    type = Enum.at(@address_types, type_bits)

    with {:ok, server, logical} <- split_address(version, type, bytes, bits) do
      {:ok, %Address{type: type, logical: logical, server: server, client: client}, rest}
    end
  end

  def decode_address(_, _), do: {:error, :invalid_address}

  defp server_address(2017, :broadcast, <<0xAA>> = server, logical) when logical in 0..3,
    do: {:ok, logical, server}

  defp server_address(2017, type, server, logical)
       when type != :broadcast and byte_size(server) in 1..16 and logical in 0..3,
       do: {:ok, logical, server}

  defp server_address(2026, :broadcast, <<0xAA>> = server, nil), do: {:ok, 0, server}

  defp server_address(2026, :wildcard, server, logical)
       when byte_size(server) in 1..15 and logical in 0..255 do
    with :ok <- validate_wildcard(server), do: {:ok, 0, <<server::binary, logical>>}
  end

  defp server_address(2026, type, server, logical)
       when type not in [:broadcast, :wildcard] and byte_size(server) <= 15 and logical in 0..255,
       do: {:ok, 0, <<server::binary, logical>>}

  defp server_address(_, _, _, _), do: {:error, :invalid_address}

  defp split_address(2017, :broadcast, <<0xAA>> = server, bits), do: {:ok, server, bits}
  defp split_address(2017, type, server, bits) when type != :broadcast, do: {:ok, server, bits}
  defp split_address(2026, :broadcast, <<0xAA>> = server, 0), do: {:ok, server, nil}

  defp split_address(2026, type, bytes, 0) when type != :broadcast do
    {server, <<logical>>} = :erlang.split_binary(bytes, byte_size(bytes) - 1)

    if type == :wildcard do
      with :ok <- validate_wildcard(server), do: {:ok, server, logical}
    else
      {:ok, server, logical}
    end
  end

  defp split_address(_, _, _, _), do: {:error, :invalid_address}

  defp validate_wildcard(<<high::4, low::4>>) when high <= 10 and (low <= 10 or low == 15),
    do: :ok

  defp validate_wildcard(<<high::4, low::4, rest::binary>>) when high <= 10 and low <= 10,
    do: validate_wildcard(rest)

  defp validate_wildcard(_), do: {:error, :invalid_address}

  def encode_fragment_2026(%Fragment{type: :first, sequence: sequence}) when sequence != 0,
    do: {:error, :invalid_fragment}

  def encode_fragment_2026(fragment), do: encode_fragment(fragment)

  def decode_fragment_2026(binary) do
    case decode_fragment(binary) do
      {:ok, %Fragment{type: :first, sequence: sequence}, _} when sequence != 0 ->
        {:error, :invalid_fragment}

      result ->
        result
    end
  end

  def encode_fragment(%Fragment{type: type, sequence: sequence})
      when type in @fragment_types and sequence in 0..4095 do
    type_bits = Enum.find_index(@fragment_types, &(&1 == type))
    {:ok, <<type_bits * 0x4000 + sequence::little-16>>}
  end

  def encode_fragment(_), do: {:error, :invalid_fragment}

  def decode_fragment(<<sequence_low, type::2, 0::2, sequence_high::4, rest::binary>>) do
    sequence = sequence_high * 256 + sequence_low
    {:ok, %Fragment{type: Enum.at(@fragment_types, type), sequence: sequence}, rest}
  end

  def decode_fragment(_), do: {:error, :invalid_fragment}
end
