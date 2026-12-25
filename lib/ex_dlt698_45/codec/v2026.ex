defmodule ExDlt69845.Codec.V2026 do
  @moduledoc false
  import Bitwise
  alias ExDlt69845.Codec.Fields
  alias ExDlt69845.Frame
  alias ExDlt69845.Frame.Management

  def valid_control?(control), do: (control &&& 0x14) == 4 and (control >>> 5) in 0..2

  def encode(frame) do
    flags =
      option_flag(frame.address, 1) ||| option_flag(frame.fragment, 2) |||
        option_flag(frame.pubsub, 4)

    with {:ok, header} <- encode_management(frame.management, flags),
         {:ok, address} <- encode_optional(frame.address, &Fields.encode_address(&1, 2026)),
         {:ok, fragment} <- encode_optional(frame.fragment, &Fields.encode_fragment_2026/1),
         {:ok, pubsub} <- encode_optional(frame.pubsub, &encode_pubsub/1) do
      {:ok, header, address <> fragment <> pubsub <> frame.payload}
    end
  end

  def decode(control, header, pdu) do
    with {:ok, management, flags} <- decode_management(header),
         {:ok, address, rest} <- decode_optional(flags, 1, pdu, &Fields.decode_address(&1, 2026)),
         {:ok, fragment, rest} <- decode_optional(flags, 2, rest, &Fields.decode_fragment_2026/1),
         {:ok, pubsub, payload} <- decode_optional(flags, 4, rest, &decode_pubsub/1) do
      {:ok,
       %Frame{
         version: 2026,
         control: control,
         management: management,
         address: address,
         fragment: fragment,
         pubsub: pubsub,
         payload: payload
       }}
    end
  end

  defp option_flag(nil, _), do: 0
  defp option_flag(_, mask), do: mask

  defp encode_optional(nil, _), do: {:ok, <<>>}
  defp encode_optional(value, encode), do: encode.(value)

  defp decode_optional(flags, mask, pdu, _) when (flags &&& mask) == 0, do: {:ok, nil, pdu}
  defp decode_optional(_, _, pdu, decode), do: decode.(pdu)

  defp encode_management(
         %Management{qos: qos, priority: priority, sequence: sequence, option_flag_bytes: width},
         flags
       )
       when qos in 0..2 and priority in 0..1 and sequence in 0..255 and width in 1..16 do
    {:ok, <<qos::2, 0::1, priority::1, width - 1::4, flags, 0::size(8 * (width - 1)), sequence>>}
  end

  defp encode_management(_, _), do: {:error, :invalid_management}

  defp decode_management(
         <<qos::2, 0::1, priority::1, length::4, flags, 0::size(8 * length), sequence>>
       )
       when qos in 0..2 and flags <= 7 do
    {:ok,
     %Management{qos: qos, priority: priority, sequence: sequence, option_flag_bytes: length + 1},
     flags}
  end

  defp decode_management(<<qos::2, 0::1, _::5, _::binary>>) when qos in 0..2,
    do: {:error, :unsupported_frame_option}

  defp decode_management(_), do: {:error, :invalid_management}

  defp encode_pubsub({command, topic})
       when command in [:publish, :subscribe] and is_binary(topic) do
    if valid_topic?(command, topic) do
      code = if command == :publish, do: 0, else: 1
      {:ok, <<code, topic::binary, 0>>}
    else
      {:error, :invalid_topic}
    end
  end

  defp encode_pubsub(_), do: {:error, :invalid_pubsub}

  defp decode_pubsub(<<code, rest::binary>>) when code in 0..1 do
    command = if code == 0, do: :publish, else: :subscribe

    case :binary.match(rest, <<0>>) do
      {size, 1} ->
        {topic, <<0, payload::binary>>} = :erlang.split_binary(rest, size)

        if valid_topic?(command, topic),
          do: {:ok, {command, topic}, payload},
          else: {:error, :invalid_topic}

      :nomatch ->
        {:error, :invalid_pubsub}
    end
  end

  defp decode_pubsub(_), do: {:error, :invalid_pubsub}

  defp valid_topic?(:publish, topic) do
    String.valid?(topic) and :binary.match(topic, [<<0>>, "#", "+", "$"]) == :nomatch
  end

  defp valid_topic?(:subscribe, topic) do
    String.valid?(topic) and :binary.match(topic, <<0>>) == :nomatch and
      not String.starts_with?(topic, "$") and
      Enum.all?(:binary.split(topic, "/", [:global]), fn level ->
        level in ["#", "+"] or :binary.match(level, ["#", "+"]) == :nomatch
      end)
  end
end
