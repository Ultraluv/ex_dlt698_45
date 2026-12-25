defmodule ExDlt69845.Codec do
  @moduledoc false
  import Bitwise

  alias ExDlt69845.Codec.{CRC, V2017, V2026}
  alias ExDlt69845.{Frame, Telemetry}

  @min_length 10
  @max_length_value 0x3FFF
  @kilobyte 1024

  def encode(frame) do
    started = System.monotonic_time()
    result = encode_frame(frame)
    version = if match?(%Frame{version: v} when v in [2017, 2026], frame), do: frame.version

    size =
      case result do
        {:ok, binary} -> byte_size(binary)
        {:error, _} -> 0
      end

    Telemetry.frame(:encode, started, size, version, result)
    result
  end

  def decode(binary) do
    started = System.monotonic_time()

    {size, version, result} =
      if is_binary(binary) do
        candidate = skip_preamble(binary)
        {byte_size(binary), detect_version(candidate), decode_frame(candidate)}
      else
        {0, nil, {:error, :invalid_input}}
      end

    Telemetry.frame(:decode, started, size, version, result)
    result
  end

  @doc false
  def encode_silent(frame), do: encode_frame(frame)

  @doc false
  def decode_silent(binary) when is_binary(binary) do
    binary |> skip_preamble() |> decode_frame()
  end

  @doc false
  def candidate_size(<<0x68, word::little-16, control, _::binary>> = binary, limit) do
    version = version(control)

    with {:ok, length, _} <- decode_length(version, word),
         :ok <- validate_control(codec(version), control),
         :ok <- check_limit(length + 2, limit),
         body_length = length - 2,
         body = binary_part(binary, 1, min(byte_size(binary) - 1, body_length)),
         {:ok, _, _} <- split_header(body, body_length) do
      {:ok, length + 2}
    end
  end

  def candidate_size(_, _), do: {:error, :incomplete_frame}

  defp check_limit(size, limit) when size <= limit, do: :ok
  defp check_limit(_, _), do: {:error, :frame_too_large}

  defp encode_frame(%Frame{version: version, control: control, payload: payload} = frame)
       when version in [2017, 2026] and control in 0..255 and is_binary(payload) do
    codec = codec(version)

    with :ok <- validate_control(codec, control),
         {:ok, fields, pdu} <- codec.encode(frame),
         length = 7 + byte_size(fields) + byte_size(pdu),
         {:ok, length_word} <- encode_length(version, frame.length_unit, length) do
      header = <<length_word::little-16, control, fields::binary>>
      hcs = CRC.checksum(header)
      body = <<header::binary, hcs::little-16, scramble(pdu, control, 0x33)::binary>>
      {:ok, <<0x68, body::binary, CRC.checksum(body)::little-16, 0x16>>}
    end
  end

  defp encode_frame(_), do: {:error, :invalid_frame}

  defp decode_frame(<<0x68, word::little-16, control, _::binary>> = binary) do
    version = version(control)
    codec = codec(version)

    with {:ok, length, unit} <- decode_length(version, word),
         :ok <- validate_control(codec, control),
         {:ok, fields, pdu} <- extract_frame(binary, length),
         {:ok, frame} <- codec.decode(control, fields, scramble(pdu, control, -0x33)) do
      {:ok, %{frame | length_unit: unit}}
    end
  end

  defp decode_frame(<<0x68, _::binary>>), do: {:error, :incomplete_frame}
  defp decode_frame(<<>>), do: {:error, :incomplete_frame}
  defp decode_frame(_), do: {:error, :invalid_start}

  defp extract_frame(binary, length) when byte_size(binary) < length + 2,
    do: {:error, :incomplete_frame}

  defp extract_frame(binary, length) when byte_size(binary) > length + 2,
    do: {:error, :trailing_data}

  defp extract_frame(<<0x68, rest::binary>>, length) do
    case :erlang.split_binary(rest, length - 2) do
      {body, <<fcs::little-16, 0x16>>} ->
        with {:ok, fields, pdu} <- split_header(body, length - 2),
             :ok <- verify_crc(body, fcs, :checksum_frame) do
          {:ok, fields, pdu}
        end

      _ ->
        {:error, :invalid_end}
    end
  end

  defp split_header(<<_::24, _::4, length_nibble::4, _::binary>> = body, body_length) do
    # The low nibble counts SA bytes minus one in 2017 and flag bytes minus one
    # in 2026. Both domains have another fixed byte after those variable bytes.
    header_size = 6 + length_nibble

    cond do
      body_length < header_size + 2 ->
        {:error, :invalid_header_length}

      byte_size(body) < header_size + 2 ->
        {:error, :incomplete_frame}

      true ->
        {header, <<hcs::little-16, pdu::binary>>} = :erlang.split_binary(body, header_size)

        with :ok <- verify_crc(header, hcs, :checksum_header) do
          <<_::24, fields::binary>> = header
          {:ok, fields, pdu}
        end
    end
  end

  defp split_header(_, _), do: {:error, :incomplete_frame}

  defp validate_control(codec, control) do
    if codec.valid_control?(control), do: :ok, else: {:error, :invalid_control}
  end

  defp verify_crc(bytes, expected, error) do
    if CRC.checksum(bytes) == expected, do: :ok, else: {:error, error}
  end

  defp encode_length(_, :bytes, length) when length in @min_length..@max_length_value,
    do: {:ok, length}

  defp encode_length(2026, :kilobytes, length)
       when rem(length, @kilobyte) == 0 and div(length, @kilobyte) in 1..@max_length_value,
       do: {:ok, 0x4000 ||| div(length, @kilobyte)}

  defp encode_length(_, _, _), do: {:error, :invalid_length}

  defp decode_length(_, word) when word in @min_length..@max_length_value,
    do: {:ok, word, :bytes}

  defp decode_length(2026, word) when word in 0x4001..0x7FFF,
    do: {:ok, (word &&& @max_length_value) * @kilobyte, :kilobytes}

  defp decode_length(_, _), do: {:error, :invalid_length}

  defp codec(2017), do: V2017
  defp codec(2026), do: V2026

  defp detect_version(<<0x68, _::16, control, _::binary>>), do: version(control)
  defp detect_version(_), do: nil

  defp version(control) when (control &&& 4) == 0, do: 2017
  defp version(_), do: 2026

  defp skip_preamble(<<0xFE, rest::binary>>), do: skip_preamble(rest)
  defp skip_preamble(binary), do: binary

  defp scramble(binary, control, _delta) when (control &&& 8) == 0, do: binary
  defp scramble(binary, _, delta), do: for(<<b <- binary>>, into: <<>>, do: <<b + delta>>)
end
