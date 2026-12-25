defmodule ExDlt69845.APDU.Data do
  @moduledoc """
  A-XDR codec for DL/T 698.45 Data types, arrays, structures, and record descriptors.

  Values use `nil`, booleans, or typed tuples such as `{:long_unsigned, 2413}`.
  Dates and descriptors keep their fixed wire bytes. Bit strings are represented
  as `{:bit_string, {bit_count, bytes}}` with zero padding. Nonfinite floats
  retain their IEEE bits.
  """
  import Bitwise

  @max_depth 32

  @doc "Decodes one Data value and returns its unconsumed suffix."
  @spec decode(binary()) :: {:ok, term(), binary()} | {:error, atom()}
  def decode(binary) when is_binary(binary), do: value(binary, @max_depth)

  @doc "Encodes one Data value."
  @spec encode(term()) :: {:ok, binary()} | {:error, atom()}
  def encode(term) do
    with {:ok, iodata} <- write(term, @max_depth), do: {:ok, IO.iodata_to_binary(iodata)}
  end

  @doc "Encodes a bare RSD (without the Data tag 90) for record requests."
  @spec encode_rsd(term()) :: {:ok, binary()} | {:error, atom()}
  def encode_rsd(rsd) do
    with {:ok, iodata} <- write_rsd(rsd, @max_depth), do: {:ok, IO.iodata_to_binary(iodata)}
  end

  @doc "Decodes a bare RSD (without the Data tag 90) and returns its suffix."
  @spec decode_rsd(binary()) :: {:ok, term(), binary()} | {:error, atom()}
  def decode_rsd(binary) when is_binary(binary), do: read_rsd(binary, @max_depth)

  @doc "Encodes a bare CSD (without the Data tag 91)."
  @spec encode_csd(term()) :: {:ok, binary()} | {:error, atom()}
  def encode_csd(csd) do
    with {:ok, iodata} <- write_csd(csd), do: {:ok, IO.iodata_to_binary(iodata)}
  end

  @doc "Decodes a bare CSD (without the Data tag 91) and returns its suffix."
  @spec decode_csd(binary()) :: {:ok, term(), binary()} | {:error, atom()}
  def decode_csd(binary) when is_binary(binary), do: read_csd(binary)

  @doc "Encodes a bare RCSD (without the Data tag 96) for record requests."
  @spec encode_rcsd(list()) :: {:ok, binary()} | {:error, atom()}
  def encode_rcsd(csds) when is_list(csds) do
    with {:ok, iodata} <- write_rcsd(csds), do: {:ok, IO.iodata_to_binary(iodata)}
  end

  @doc "Decodes a bare RCSD (without the Data tag 96) and returns its suffix."
  @spec decode_rcsd(binary()) :: {:ok, list(), binary()} | {:error, atom()}
  def decode_rcsd(binary) when is_binary(binary), do: read_rcsd(binary)

  @doc "Encodes a bare MS (without the Data tag 92)."
  @spec encode_ms(term()) :: {:ok, binary()} | {:error, atom()}
  def encode_ms(ms) do
    with {:ok, iodata} <- write_ms(ms, @max_depth), do: {:ok, IO.iodata_to_binary(iodata)}
  end

  @doc "Decodes a bare MS (without the Data tag 92) and returns its suffix."
  @spec decode_ms(binary()) :: {:ok, term(), binary()} | {:error, atom()}
  def decode_ms(binary) when is_binary(binary), do: read_ms(binary, @max_depth)

  @doc """
  Converts a DL/T 698.45 `date_time_s` value (`{:date_time_s, <<_::56>>}` or raw 7-byte
  binary) into a `NaiveDateTime`. Returns `{:error, :invalid_date_time}` for wildcard
  bytes (`0xFFFF`/`0xFF`) or invalid calendar dates.
  """
  @spec date_time_s_to_naive_datetime({:date_time_s, <<_::56>>} | <<_::56>>) ::
          {:ok, NaiveDateTime.t()} | {:error, :invalid_date_time}
  def date_time_s_to_naive_datetime({:date_time_s, bytes}) when is_binary(bytes),
    do: date_time_s_to_naive_datetime(bytes)

  def date_time_s_to_naive_datetime(<<year::16, month, day, hour, minute, second>>)
      when year != 0xFFFF do
    case NaiveDateTime.new(year, month, day, hour, minute, second) do
      {:ok, ndt} -> {:ok, ndt}
      {:error, _} -> {:error, :invalid_date_time}
    end
  end

  def date_time_s_to_naive_datetime(bytes) when is_binary(bytes),
    do: {:error, :invalid_date_time}

  @doc "Converts a `NaiveDateTime` into a `{:date_time_s, <<_::56>>}` A-XDR tuple."
  @spec naive_datetime_to_date_time_s(NaiveDateTime.t()) :: {:date_time_s, <<_::56>>}
  def naive_datetime_to_date_time_s(%NaiveDateTime{
        year: year,
        month: month,
        day: day,
        hour: hour,
        minute: minute,
        second: second
      })
      when year in 0..65_534 do
    {:date_time_s, <<year::16, month, day, hour, minute, second>>}
  end

  @doc """
  Converts a DL/T 698.45 `date_time` value (`{:date_time, <<_::80>>}` or raw 10-byte
  binary) into a `NaiveDateTime` with millisecond precision.
  """
  @spec date_time_to_naive_datetime({:date_time, <<_::80>>} | <<_::80>>) ::
          {:ok, NaiveDateTime.t()} | {:error, :invalid_date_time}
  def date_time_to_naive_datetime({:date_time, bytes}) when is_binary(bytes),
    do: date_time_to_naive_datetime(bytes)

  def date_time_to_naive_datetime(<<year::16, month, day, _dow, hour, minute, second, ms::16>>)
      when year != 0xFFFF and ms in 0..999 do
    case NaiveDateTime.new(year, month, day, hour, minute, second, {ms * 1_000, 3}) do
      {:ok, ndt} -> {:ok, ndt}
      {:error, _} -> {:error, :invalid_date_time}
    end
  end

  def date_time_to_naive_datetime(bytes) when is_binary(bytes),
    do: {:error, :invalid_date_time}

  @doc """
  Converts a `NaiveDateTime` into a `{:date_time, <<_::80>>}` A-XDR tuple.
  Per DL/T 698.45 Table 30, `day_of_week` uses `0` for Sunday and `1..6` for Monday–Saturday.
  """
  @spec naive_datetime_to_date_time(NaiveDateTime.t()) :: {:date_time, <<_::80>>}
  def naive_datetime_to_date_time(%NaiveDateTime{
        year: year,
        month: month,
        day: day,
        hour: hour,
        minute: minute,
        second: second,
        microsecond: {us, _precision}
      })
      when year in 0..65_534 do
    dow = rem(:calendar.day_of_the_week({year, month, day}), 7)
    ms = div(us, 1_000)
    {:date_time, <<year::16, month, day, dow, hour, minute, second, ms::16>>}
  end

  @integers [
    {5, :double_long, 32, :signed},
    {6, :double_long_unsigned, 32, :unsigned},
    {15, :integer, 8, :signed},
    {16, :long, 16, :signed},
    {17, :unsigned, 8, :unsigned},
    {18, :long_unsigned, 16, :unsigned},
    {20, :long64, 64, :signed},
    {21, :long64_unsigned, 64, :unsigned},
    {22, :enum, 8, :unsigned}
  ]

  for {tag, type, width, signedness} <- @integers do
    defp value(
           <<unquote(tag), number::unquote(Macro.var(signedness, nil))-size(unquote(width)),
             rest::binary>>,
           _
         ),
         do: {:ok, {unquote(type), number}, rest}
  end

  defp value(<<0, rest::binary>>, _), do: {:ok, nil, rest}
  defp value(<<3, flag, rest::binary>>, _) when flag in 0..1, do: {:ok, flag == 1, rest}

  @strings %{
    9 => :octet_string,
    10 => :visible_string,
    12 => :utf8_string,
    85 => :tsa,
    86 => :mac,
    87 => :rn
  }
  defp value(<<tag, rest::binary>>, _) when is_map_key(@strings, tag) do
    type = Map.fetch!(@strings, tag)

    with {:ok, bytes, tail} <- read_octets(rest),
         true <- valid_string?(type, bytes) do
      {:ok, {type, bytes}, tail}
    else
      _ -> {:error, :invalid_data}
    end
  end

  defp value(<<4, rest::binary>>, _) do
    with {:ok, bits, rest} <- length_prefix(rest),
         bytes = div(bits + 7, 8),
         true <- bytes <= byte_size(rest) do
      {encoded, tail} = :erlang.split_binary(rest, bytes)
      padding = bytes * 8 - bits

      if zero_padding?(encoded, padding),
        do: {:ok, {:bit_string, {bits, encoded}}, tail},
        else: {:error, :invalid_data}
    else
      _ -> {:error, :invalid_data}
    end
  end

  defp value(<<23, number::float-32, rest::binary>>, _), do: {:ok, {:float32, number}, rest}
  defp value(<<24, number::float-64, rest::binary>>, _), do: {:ok, {:float64, number}, rest}
  defp value(<<23, bits::32, rest::binary>>, _), do: {:ok, {:float32_bits, bits}, rest}
  defp value(<<24, bits::64, rest::binary>>, _), do: {:ok, {:float64_bits, bits}, rest}

  @fixed_octets [
    {25, :date_time, 10},
    {26, :date, 5},
    {27, :time, 3},
    {28, :date_time_s, 7},
    {80, :oi, 2},
    {81, :oad, 4},
    {83, :omd, 4}
  ]

  for {tag, type, width} <- @fixed_octets do
    defp value(<<unquote(tag), bytes::binary-size(unquote(width)), rest::binary>>, _),
      do: {:ok, {unquote(type), bytes}, rest}
  end

  defp value(<<84, unit, interval::16, rest::binary>>, _) when unit in 0..5,
    do: {:ok, {:ti, {unit, interval}}, rest}

  defp value(<<89, exponent::signed-8, unit, rest::binary>>, _),
    do: {:ok, {:scaler_unit, {exponent, unit}}, rest}

  defp value(<<82, rest::binary>>, _) do
    with {:ok, road, tail} <- read_road(rest) do
      {:ok, {:road, road}, tail}
    end
  end

  defp value(<<88, rest::binary>>, depth) when depth > 0 do
    with {:ok, region, tail} <- read_region(rest, depth - 1) do
      {:ok, {:region, region}, tail}
    end
  end

  defp value(<<90, rest::binary>>, depth) when depth > 0 do
    with {:ok, rsd, tail} <- read_rsd(rest, depth - 1) do
      {:ok, {:rsd, rsd}, tail}
    end
  end

  defp value(<<91, rest::binary>>, _) do
    with {:ok, csd, tail} <- read_csd(rest) do
      {:ok, {:csd, csd}, tail}
    end
  end

  defp value(<<92, rest::binary>>, depth) when depth > 0 do
    with {:ok, ms, tail} <- read_ms(rest, depth - 1) do
      {:ok, {:ms, ms}, tail}
    end
  end

  defp value(<<93, rest::binary>>, _) do
    with {:ok, sid, tail} <- read_sid(rest) do
      {:ok, {:sid, sid}, tail}
    end
  end

  defp value(<<94, rest::binary>>, _) do
    with {:ok, sid, rest} <- read_sid(rest),
         {:ok, mac, tail} <- read_octets(rest) do
      {:ok, {:sid_mac, {sid, mac}}, tail}
    end
  end

  defp value(<<95, baud, parity, data_bits, stop_bits, flow_control, rest::binary>>, _) do
    {:ok, {:comdcb, {baud, parity, data_bits, stop_bits, flow_control}}, rest}
  end

  defp value(<<96, rest::binary>>, _) do
    with {:ok, rcsd, tail} <- read_rcsd(rest) do
      {:ok, {:rcsd, rcsd}, tail}
    end
  end

  defp value(<<97, rest::binary>>, depth) when depth > 0 do
    case value(rest, depth - 1) do
      {:ok, data, <<quality, tail::binary>>} -> {:ok, {:vqds, {data, quality}}, tail}
      {:ok, _, <<>>} -> {:error, :invalid_data}
      error -> error
    end
  end

  defp value(<<tag, rest::binary>>, depth) when tag in [1, 2] and depth > 0 do
    with {:ok, count, rest} <- length_prefix(rest),
         true <- count <= byte_size(rest),
         {:ok, values, tail} <- collection(rest, count, depth - 1, []) do
      {:ok, {if(tag == 1, do: :array, else: :structure), values}, tail}
    else
      false -> {:error, :invalid_data}
      error -> error
    end
  end

  defp value(<<tag, _::binary>>, 0) when tag in [1, 2, 88, 90, 92, 97],
    do: {:error, :data_depth_limit}

  @fixed_tags Enum.map(@integers, &elem(&1, 0)) ++
                Enum.map(@fixed_octets, &elem(&1, 0)) ++
                [3, 23, 24, 82, 84, 88, 89, 90, 91, 92, 93, 94, 95, 96, 97]
  defp value(<<tag, _::binary>>, _) when tag in @fixed_tags,
    do: {:error, :invalid_data}

  defp value(<<>>, _), do: {:error, :invalid_data}
  defp value(_, _), do: {:error, :unsupported_data_type}

  for {tag, type, width, signedness} <- @integers do
    {min, max} =
      case signedness do
        :signed -> {-(1 <<< (width - 1)), (1 <<< (width - 1)) - 1}
        :unsigned -> {0, (1 <<< width) - 1}
      end

    defp write({unquote(type), number}, _) when number in unquote(min)..unquote(max),
      do: {:ok, <<unquote(tag), number::size(unquote(width))>>}
  end

  for {tag, type, width} <- @fixed_octets do
    defp write({unquote(type), bytes}, _)
         when is_binary(bytes) and byte_size(bytes) == unquote(width),
         do: {:ok, [unquote(tag), bytes]}
  end

  @string_tags Map.new(@strings, fn {tag, type} -> {type, tag} end)
  defp write({type, bytes}, _)
       when is_map_key(@string_tags, type) and is_binary(bytes) and byte_size(bytes) <= 0xFFFFFFFF do
    if valid_string?(type, bytes),
      do: {:ok, [Map.fetch!(@string_tags, type), encode_length(byte_size(bytes)), bytes]},
      else: {:error, :invalid_data}
  end

  defp write(nil, _), do: {:ok, <<0>>}
  defp write(false, _), do: {:ok, <<3, 0>>}
  defp write(true, _), do: {:ok, <<3, 1>>}

  defp write({:bit_string, {bits, bytes}}, _)
       when bits in 0..0xFFFFFFFF and is_binary(bytes) and byte_size(bytes) == div(bits + 7, 8) do
    if zero_padding?(bytes, byte_size(bytes) * 8 - bits),
      do: {:ok, [4, encode_length(bits), bytes]},
      else: {:error, :invalid_data}
  end

  <<max_float32::float-32>> = <<0x7F, 0x7F, 0xFF, 0xFF>>
  @max_float32 max_float32

  defp write({:float32, number}, _)
       when is_float(number) and abs(number) <= @max_float32,
       do: {:ok, <<23, number::float-32>>}

  defp write({:float64, number}, _) when is_float(number), do: {:ok, <<24, number::float-64>>}
  defp write({:float32_bits, bits}, _) when bits in 0..0xFFFFFFFF, do: {:ok, <<23, bits::32>>}

  defp write({:float64_bits, bits}, _) when bits in 0..0xFFFFFFFFFFFFFFFF,
    do: {:ok, <<24, bits::64>>}

  defp write({:ti, {unit, interval}}, _) when unit in 0..5 and interval in 0..65_535,
    do: {:ok, <<84, unit, interval::16>>}

  defp write({:scaler_unit, {exponent, unit}}, _) when exponent in -128..127 and unit in 0..255,
    do: {:ok, <<89, exponent::signed-8, unit>>}

  defp write({:road, road}, _) do
    with {:ok, encoded} <- write_road(road), do: {:ok, [82, encoded]}
  end

  defp write({:region, region}, depth) when depth > 0 do
    with {:ok, encoded} <- write_region(region, depth - 1), do: {:ok, [88, encoded]}
  end

  defp write({:rsd, rsd}, depth) when depth > 0 do
    with {:ok, encoded} <- write_rsd(rsd, depth - 1), do: {:ok, [90, encoded]}
  end

  defp write({:csd, csd}, _) do
    with {:ok, encoded} <- write_csd(csd), do: {:ok, [91, encoded]}
  end

  defp write({:ms, ms}, depth) when depth > 0 do
    with {:ok, encoded} <- write_ms(ms, depth - 1), do: {:ok, [92, encoded]}
  end

  defp write({:sid, sid}, _) do
    with {:ok, encoded} <- write_sid(sid), do: {:ok, [93, encoded]}
  end

  defp write({:sid_mac, {sid, mac}}, _) when is_binary(mac) and byte_size(mac) <= 0xFFFFFFFF do
    with {:ok, encoded_sid} <- write_sid(sid) do
      {:ok, [94, encoded_sid, encode_length(byte_size(mac)), mac]}
    end
  end

  defp write({:comdcb, {baud, parity, data_bits, stop_bits, flow_control}}, _)
       when baud in 0..255 and parity in 0..255 and data_bits in 0..255 and stop_bits in 0..255 and
              flow_control in 0..255 do
    {:ok, <<95, baud, parity, data_bits, stop_bits, flow_control>>}
  end

  defp write({:rcsd, csds}, _) when is_list(csds) do
    with {:ok, encoded} <- write_rcsd(csds), do: {:ok, [96, encoded]}
  end

  defp write({:vqds, {data, quality}}, depth) when quality in 0..255 and depth > 0 do
    with {:ok, encoded} <- write(data, depth - 1), do: {:ok, [97, encoded, quality]}
  end

  defp write({type, values}, depth) when type in [:array, :structure] and depth > 0 do
    with {:ok, parts, count} <- write_collection(values, depth - 1, [], 0) do
      tag = if type == :array, do: 1, else: 2
      {:ok, [tag, encode_length(count), parts]}
    end
  end

  defp write({type, _}, 0) when type in [:array, :structure, :region, :rsd, :ms, :vqds],
    do: {:error, :data_depth_limit}

  defp write(_, _), do: {:error, :invalid_data}

  # ROAD / Region / SID helpers

  defp read_road(<<oad::binary-size(4), rest::binary>>) do
    with {:ok, count, rest} <- length_prefix(rest),
         true <- count * 4 <= byte_size(rest) do
      {related, tail} = :erlang.split_binary(rest, count * 4)
      {:ok, {oad, for(<<item::binary-size(4) <- related>>, do: item)}, tail}
    else
      _ -> {:error, :invalid_data}
    end
  end

  defp read_road(_), do: {:error, :invalid_data}

  defp write_road({<<_::32>> = oad, related}) when is_list(related) do
    with {:ok, count} <- count_oads(related, 0) do
      {:ok, [oad, encode_length(count), related]}
    end
  end

  defp write_road(_), do: {:error, :invalid_data}

  defp read_region(<<boundary, rest::binary>>, depth) when boundary in 0..3 and depth > 0 do
    with {:ok, lower, rest} <- value(rest, depth - 1),
         {:ok, upper, tail} <- value(rest, depth - 1) do
      {:ok, {boundary, lower, upper}, tail}
    end
  end

  defp read_region(_, 0), do: {:error, :data_depth_limit}
  defp read_region(_, _), do: {:error, :invalid_data}

  defp write_region({boundary, lower, upper}, depth) when boundary in 0..3 and depth > 0 do
    with {:ok, lower} <- write(lower, depth - 1),
         {:ok, upper} <- write(upper, depth - 1) do
      {:ok, [boundary, lower, upper]}
    end
  end

  defp write_region(_, 0), do: {:error, :data_depth_limit}
  defp write_region(_, _), do: {:error, :invalid_data}

  defp read_sid(<<indicator::32, rest::binary>>) do
    with {:ok, additional, tail} <- read_octets(rest) do
      {:ok, {indicator, additional}, tail}
    end
  end

  defp read_sid(_), do: {:error, :invalid_data}

  defp write_sid({indicator, additional})
       when is_integer(indicator) and indicator in 0..0xFFFFFFFF and is_binary(additional) and
              byte_size(additional) <= 0xFFFFFFFF do
    {:ok, [<<indicator::32>>, encode_length(byte_size(additional)), additional]}
  end

  defp write_sid(_), do: {:error, :invalid_data}

  # CSD / RCSD helpers

  defp read_csd(<<0, oad::binary-size(4), tail::binary>>), do: {:ok, {:oad, oad}, tail}

  defp read_csd(<<1, rest::binary>>) do
    with {:ok, road, tail} <- read_road(rest) do
      {:ok, {:road, road}, tail}
    end
  end

  defp read_csd(_), do: {:error, :invalid_data}

  defp write_csd({:oad, <<_::32>> = oad}), do: {:ok, [0, oad]}

  defp write_csd({:road, road}) do
    with {:ok, encoded} <- write_road(road), do: {:ok, [1, encoded]}
  end

  defp write_csd(_), do: {:error, :invalid_data}

  defp read_rcsd(binary) do
    with {:ok, count, rest} <- length_prefix(binary),
         true <- count * 5 <= byte_size(rest),
         {:ok, csds, tail} <- read_csd_list(rest, count, []) do
      {:ok, csds, tail}
    else
      false -> {:error, :invalid_data}
      error -> error
    end
  end

  defp read_csd_list(rest, 0, acc), do: {:ok, Enum.reverse(acc), rest}

  defp read_csd_list(binary, count, acc) do
    with {:ok, csd, rest} <- read_csd(binary) do
      read_csd_list(rest, count - 1, [csd | acc])
    end
  end

  defp write_rcsd(csds) do
    with {:ok, parts, count} <- write_csd_list(csds, [], 0) do
      {:ok, [encode_length(count), parts]}
    end
  end

  defp write_csd_list([], acc, count), do: {:ok, Enum.reverse(acc), count}

  defp write_csd_list([csd | rest], acc, count) when count < 0xFFFFFFFF do
    with {:ok, encoded} <- write_csd(csd) do
      write_csd_list(rest, [encoded | acc], count + 1)
    end
  end

  defp write_csd_list(_, _, _), do: {:error, :invalid_data}

  # MS helpers

  defp read_ms(<<0, tail::binary>>, _), do: {:ok, :none, tail}
  defp read_ms(<<1, tail::binary>>, _), do: {:ok, :all, tail}

  defp read_ms(<<2, rest::binary>>, _) do
    with {:ok, count, rest} <- length_prefix(rest),
         true <- count <= byte_size(rest) do
      {bytes, tail} = :erlang.split_binary(rest, count)
      {:ok, {:user_types, :binary.bin_to_list(bytes)}, tail}
    else
      _ -> {:error, :invalid_data}
    end
  end

  defp read_ms(<<3, rest::binary>>, _) do
    with {:ok, count, rest} <- length_prefix(rest),
         true <- count * 3 <= byte_size(rest),
         {:ok, tsas, tail} <- read_tsa_list(rest, count, []) do
      {:ok, {:addresses, tsas}, tail}
    else
      false -> {:error, :invalid_data}
      error -> error
    end
  end

  defp read_ms(<<tag, rest::binary>>, _) when tag in [4, 8] do
    with {:ok, count, rest} <- length_prefix(rest),
         true <- count * 2 <= byte_size(rest) do
      {bytes, tail} = :erlang.split_binary(rest, count * 2)
      items = for <<v::16 <- bytes>>, do: v
      type = if tag == 4, do: :config_indices, else: :device_types
      {:ok, {type, items}, tail}
    else
      _ -> {:error, :invalid_data}
    end
  end

  defp read_ms(<<tag, rest::binary>>, depth) when tag in 5..7 and depth > 0 do
    with {:ok, count, rest} <- length_prefix(rest),
         true <- count * 3 <= byte_size(rest),
         {:ok, regions, tail} <- read_region_list(rest, count, depth - 1, []) do
      type =
        case tag do
          5 -> :user_type_regions
          6 -> :address_regions
          7 -> :config_index_regions
        end

      {:ok, {type, regions}, tail}
    else
      false -> {:error, :invalid_data}
      error -> error
    end
  end

  defp read_ms(<<tag, _::binary>>, 0) when tag in 5..7, do: {:error, :data_depth_limit}
  defp read_ms(<<9, logical, tail::binary>>, _), do: {:ok, {:logical_device, logical}, tail}
  defp read_ms(_, _), do: {:error, :invalid_data}

  defp write_ms(:none, _), do: {:ok, <<0>>}
  defp write_ms(:all, _), do: {:ok, <<1>>}

  defp write_ms({:user_types, types}, _) when is_list(types) do
    if Enum.all?(types, &(&1 in 0..255)) and length(types) <= 0xFFFFFFFF do
      {:ok, [2, encode_length(length(types)), :binary.list_to_bin(types)]}
    else
      {:error, :invalid_data}
    end
  end

  defp write_ms({:addresses, tsas}, _) when is_list(tsas) do
    with {:ok, parts, count} <- write_tsa_list(tsas, [], 0) do
      {:ok, [3, encode_length(count), parts]}
    end
  end

  defp write_ms({type, items}, _)
       when type in [:config_indices, :device_types] and is_list(items) do
    if Enum.all?(items, &(&1 in 0..65_535)) and length(items) <= 0xFFFFFFFF do
      tag = if type == :config_indices, do: 4, else: 8
      encoded = for item <- items, into: <<>>, do: <<item::16>>
      {:ok, [tag, encode_length(length(items)), encoded]}
    else
      {:error, :invalid_data}
    end
  end

  defp write_ms({type, regions}, depth)
       when type in [:user_type_regions, :address_regions, :config_index_regions] and
              is_list(regions) and depth > 0 do
    with {:ok, parts, count} <- write_region_list(regions, depth - 1, [], 0) do
      tag =
        case type do
          :user_type_regions -> 5
          :address_regions -> 6
          :config_index_regions -> 7
        end

      {:ok, [tag, encode_length(count), parts]}
    end
  end

  defp write_ms({type, _}, 0)
       when type in [:user_type_regions, :address_regions, :config_index_regions],
       do: {:error, :data_depth_limit}

  defp write_ms({:logical_device, logical}, _) when logical in 0..255,
    do: {:ok, <<9, logical>>}

  defp write_ms(_, _), do: {:error, :invalid_data}

  # RSD helpers

  defp read_rsd(<<0, tail::binary>>, _), do: {:ok, :none, tail}

  defp read_rsd(<<1, oad::binary-size(4), rest::binary>>, depth) when depth > 0 do
    with {:ok, data, tail} <- value(rest, depth - 1) do
      {:ok, {:selector1, oad, data}, tail}
    end
  end

  defp read_rsd(<<2, rest::binary>>, depth) when depth > 0 do
    with {:ok, {oad, from, to, step}, tail} <- read_selector2(rest, depth - 1) do
      {:ok, {:selector2, oad, from, to, step}, tail}
    end
  end

  defp read_rsd(<<3, rest::binary>>, depth) when depth > 0 do
    with {:ok, count, rest} <- length_prefix(rest),
         true <- count * 7 <= byte_size(rest),
         {:ok, items, tail} <- read_selector2_list(rest, count, depth - 1, []) do
      {:ok, {:selector3, items}, tail}
    else
      false -> {:error, :invalid_data}
      error -> error
    end
  end

  defp read_rsd(<<tag, timestamp::binary-size(7), rest::binary>>, depth)
       when tag in [4, 5] and depth > 0 do
    with {:ok, ms, tail} <- read_ms(rest, depth - 1) do
      name = if tag == 4, do: :selector4, else: :selector5
      {:ok, {name, timestamp, ms}, tail}
    end
  end

  defp read_rsd(
         <<tag, from::binary-size(7), to::binary-size(7), unit, interval::16, rest::binary>>,
         depth
       )
       when tag in 6..8 and unit in 0..5 and depth > 0 do
    with {:ok, ms, tail} <- read_ms(rest, depth - 1) do
      name =
        case tag do
          6 -> :selector6
          7 -> :selector7
          8 -> :selector8
        end

      {:ok, {name, from, to, {unit, interval}, ms}, tail}
    end
  end

  defp read_rsd(<<9, nth, tail::binary>>, _), do: {:ok, {:selector9, nth}, tail}

  defp read_rsd(<<10, count, rest::binary>>, depth) when depth > 0 do
    with {:ok, ms, tail} <- read_ms(rest, depth - 1) do
      {:ok, {:selector10, count, ms}, tail}
    end
  end

  defp read_rsd(<<11, rest::binary>>, depth) when depth > 0 do
    with {:ok, count, rest} <- length_prefix(rest),
         true <- count <= byte_size(rest),
         {:ok, items, tail} <- read_rsd_list(rest, count, depth - 1, []) do
      {:ok, {:selector11, items}, tail}
    else
      false -> {:error, :invalid_data}
      error -> error
    end
  end

  defp read_rsd(<<tag, _::binary>>, 0) when tag in [1, 2, 3, 4, 5, 6, 7, 8, 10, 11],
    do: {:error, :data_depth_limit}

  defp read_rsd(_, _), do: {:error, :invalid_data}

  defp write_rsd(:none, _), do: {:ok, <<0>>}

  defp write_rsd({:selector1, <<_::32>> = oad, data}, depth) when depth > 0 do
    with {:ok, encoded} <- write(data, depth - 1) do
      {:ok, [1, oad, encoded]}
    end
  end

  defp write_rsd({:selector2, oad, from, to, step}, depth) when depth > 0 do
    with {:ok, encoded} <- write_selector2({oad, from, to, step}, depth - 1) do
      {:ok, [2, encoded]}
    end
  end

  defp write_rsd({:selector3, items}, depth) when is_list(items) and depth > 0 do
    with {:ok, parts, count} <- write_selector2_list(items, depth - 1, [], 0) do
      {:ok, [3, encode_length(count), parts]}
    end
  end

  defp write_rsd({tag, <<_::56>> = timestamp, ms}, depth)
       when tag in [:selector4, :selector5] and depth > 0 do
    with {:ok, encoded_ms} <- write_ms(ms, depth - 1) do
      code = if tag == :selector4, do: 4, else: 5
      {:ok, [code, timestamp, encoded_ms]}
    end
  end

  defp write_rsd({tag, <<_::56>> = from, <<_::56>> = to, {unit, interval}, ms}, depth)
       when tag in [:selector6, :selector7, :selector8] and unit in 0..5 and interval in 0..65_535 and
              depth > 0 do
    with {:ok, encoded_ms} <- write_ms(ms, depth - 1) do
      code =
        case tag do
          :selector6 -> 6
          :selector7 -> 7
          :selector8 -> 8
        end

      {:ok, [code, from, to, <<unit, interval::16>>, encoded_ms]}
    end
  end

  defp write_rsd({:selector9, nth}, _) when nth in 0..255, do: {:ok, <<9, nth>>}

  defp write_rsd({:selector10, count, ms}, depth) when count in 0..255 and depth > 0 do
    with {:ok, encoded_ms} <- write_ms(ms, depth - 1) do
      {:ok, [10, count, encoded_ms]}
    end
  end

  defp write_rsd({:selector11, items}, depth) when is_list(items) and depth > 0 do
    with {:ok, parts, count} <- write_rsd_list(items, depth - 1, [], 0) do
      {:ok, [11, encode_length(count), parts]}
    end
  end

  defp write_rsd(tuple, 0) when is_tuple(tuple), do: {:error, :data_depth_limit}
  defp write_rsd(_, _), do: {:error, :invalid_data}

  defp read_selector2(<<oad::binary-size(4), rest::binary>>, depth) do
    with {:ok, from, rest} <- value(rest, depth),
         {:ok, to, rest} <- value(rest, depth),
         {:ok, step, tail} <- value(rest, depth) do
      {:ok, {oad, from, to, step}, tail}
    end
  end

  defp read_selector2(_, _), do: {:error, :invalid_data}

  defp write_selector2({<<_::32>> = oad, from, to, step}, depth) do
    with {:ok, from_bin} <- write(from, depth),
         {:ok, to_bin} <- write(to, depth),
         {:ok, step_bin} <- write(step, depth) do
      {:ok, [oad, from_bin, to_bin, step_bin]}
    end
  end

  defp write_selector2(_, _), do: {:error, :invalid_data}

  defp read_selector2_list(rest, 0, _, acc), do: {:ok, Enum.reverse(acc), rest}

  defp read_selector2_list(binary, count, depth, acc) do
    with {:ok, item, rest} <- read_selector2(binary, depth) do
      read_selector2_list(rest, count - 1, depth, [item | acc])
    end
  end

  defp write_selector2_list([], _, acc, count), do: {:ok, Enum.reverse(acc), count}

  defp write_selector2_list([item | rest], depth, acc, count) when count < 0xFFFFFFFF do
    with {:ok, encoded} <- write_selector2(item, depth) do
      write_selector2_list(rest, depth, [encoded | acc], count + 1)
    end
  end

  defp write_selector2_list(_, _, _, _), do: {:error, :invalid_data}

  defp read_rsd_list(rest, 0, _, acc), do: {:ok, Enum.reverse(acc), rest}

  defp read_rsd_list(binary, count, depth, acc) do
    with {:ok, item, rest} <- read_rsd(binary, depth) do
      read_rsd_list(rest, count - 1, depth, [item | acc])
    end
  end

  defp write_rsd_list([], _, acc, count), do: {:ok, Enum.reverse(acc), count}

  defp write_rsd_list([item | rest], depth, acc, count) when count < 0xFFFFFFFF do
    with {:ok, encoded} <- write_rsd(item, depth) do
      write_rsd_list(rest, depth, [encoded | acc], count + 1)
    end
  end

  defp write_rsd_list(_, _, _, _), do: {:error, :invalid_data}

  defp read_tsa_list(rest, 0, acc), do: {:ok, Enum.reverse(acc), rest}

  defp read_tsa_list(binary, count, acc) do
    with {:ok, bytes, rest} <- read_octets(binary),
         true <- valid_string?(:tsa, bytes) do
      read_tsa_list(rest, count - 1, [bytes | acc])
    else
      _ -> {:error, :invalid_data}
    end
  end

  defp write_tsa_list([], acc, count), do: {:ok, Enum.reverse(acc), count}

  defp write_tsa_list([tsa | rest], acc, count)
       when is_binary(tsa) and byte_size(tsa) in 2..17 and count < 0xFFFFFFFF do
    write_tsa_list(rest, [[encode_length(byte_size(tsa)), tsa] | acc], count + 1)
  end

  defp write_tsa_list(_, _, _), do: {:error, :invalid_data}

  defp read_region_list(rest, 0, _, acc), do: {:ok, Enum.reverse(acc), rest}

  defp read_region_list(binary, count, depth, acc) do
    with {:ok, region, rest} <- read_region(binary, depth) do
      read_region_list(rest, count - 1, depth, [region | acc])
    end
  end

  defp write_region_list([], _, acc, count), do: {:ok, Enum.reverse(acc), count}

  defp write_region_list([region | rest], depth, acc, count) when count < 0xFFFFFFFF do
    with {:ok, encoded} <- write_region(region, depth) do
      write_region_list(rest, depth, [encoded | acc], count + 1)
    end
  end

  defp write_region_list(_, _, _, _), do: {:error, :invalid_data}

  # Low-level primitives

  defp read_octets(binary) do
    with {:ok, length, rest} <- length_prefix(binary),
         true <- length <= byte_size(rest) do
      {bytes, tail} = :erlang.split_binary(rest, length)
      {:ok, bytes, tail}
    else
      _ -> {:error, :invalid_data}
    end
  end

  defp count_oads([], count), do: {:ok, count}

  defp count_oads([<<_::32>> | rest], count) when count < 0xFFFFFFFF,
    do: count_oads(rest, count + 1)

  defp count_oads(_, _), do: {:error, :invalid_data}

  defp write_collection([], _, parts, count), do: {:ok, Enum.reverse(parts), count}

  defp write_collection([value | rest], depth, parts, count) when count < 0xFFFFFFFF do
    with {:ok, part} <- write(value, depth) do
      write_collection(rest, depth, [part | parts], count + 1)
    end
  end

  defp write_collection(_, _, _, _), do: {:error, :invalid_data}

  defp zero_padding?(_, 0), do: true
  defp zero_padding?(bytes, padding), do: (:binary.last(bytes) &&& (1 <<< padding) - 1) == 0

  defp valid_string?(:octet_string, _), do: true
  defp valid_string?(type, _) when type in [:mac, :rn], do: true
  defp valid_string?(:tsa, bytes), do: byte_size(bytes) in 2..17
  defp valid_string?(:visible_string, bytes), do: visible_ascii?(bytes)
  defp valid_string?(:utf8_string, bytes), do: String.valid?(bytes)

  defp visible_ascii?(<<>>), do: true
  defp visible_ascii?(<<byte, rest::binary>>) when byte in 0x20..0x7E, do: visible_ascii?(rest)
  defp visible_ascii?(_), do: false

  defp collection(rest, 0, _, values), do: {:ok, Enum.reverse(values), rest}

  defp collection(binary, count, depth, values) do
    with {:ok, value, rest} <- value(binary, depth) do
      collection(rest, count - 1, depth, [value | values])
    end
  end

  @doc false
  def length_prefix(<<0::1, count::7, rest::binary>>), do: {:ok, count, rest}

  def length_prefix(<<1::1, width::7, count::size(width * 8), rest::binary>>)
      when width in 1..4 and count >= 128 and count >= 1 <<< (8 * (width - 1)),
      do: {:ok, count, rest}

  def length_prefix(binary) when is_binary(binary), do: {:error, :invalid_data}

  @doc false
  def encode_length(count) when count in 0..127, do: <<count>>

  def encode_length(count) when count in 128..0xFFFFFFFF do
    bytes = :binary.encode_unsigned(count)
    <<1::1, byte_size(bytes)::7, bytes::binary>>
  end
end
