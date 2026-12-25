defmodule ExDlt69845.APDU.Compact do
  @moduledoc """
  Codec for DL/T 698.45—2026 compact services (§§7.4.11–7.4.13, Tables 114–136):

  * `COMPACT-GET` (`0x45` / `0xC5`): Normal `[1]`, NormalList `[2]`, Record `[3]`
  * `COMPACT-SET` (`0x46` / `0xC6`): Normal `[1]`, NormalList `[2]`
  * `COMPACT-PROXY` (`0x49` / `0xC9`): GetNormal `[1]`, GetRecord `[2]`, Set `[3]`,
    SetThenGet `[4]`, Action `[5]`, ActionThenGet `[6]`
  """
  import Bitwise
  alias ExDlt69845.APDU
  alias ExDlt69845.APDU.{Data, Get, Set}

  @type get_result :: {:data, term()} | {:dar, byte()}
  @type compact_record :: {:dar, byte()} | {:rows, [[term()]]}

  @doc "Encodes a COMPACT-GET Normal (0x45 0x01) APDU."
  @spec encode_get_request(0..63, <<_::32>>, APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_get_request(piid, oad, time_tag \\ nil) do
    with {:ok, <<0x05, rest::binary>>} <- Get.encode_request(piid, oad, time_tag) do
      {:ok, <<0x45, rest::binary>>}
    end
  end

  @doc "Encodes a COMPACT-GET NormalList (0x45 0x02) APDU."
  @spec encode_get_list_request(0..63, [<<_::32>>], APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_get_list_request(piid, oads, time_tag \\ nil) do
    with {:ok, <<0x05, rest::binary>>} <- Get.encode_list_request(piid, oads, time_tag) do
      {:ok, <<0x45, rest::binary>>}
    end
  end

  @doc "Encodes a COMPACT-GET Record (0x45 0x03) APDU."
  @spec encode_get_record_request(0..63, <<_::32>>, term(), list(), APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_get_record_request(piid, oad, rsd, rcsd, time_tag \\ nil) do
    with {:ok, <<0x05, rest::binary>>} <-
           Get.encode_record_request(piid, oad, rsd, rcsd, time_tag) do
      {:ok, <<0x45, rest::binary>>}
    end
  end

  @doc "Decodes and matches a CompactGetResponseNormal (0xC5 0x01) APDU."
  @spec get_response(binary(), 0..63) ::
          {:ok, get_result(), APDU.metadata()} | {:error, atom()} | :unmatched
  def get_response(<<0xC5, 1, response_piid, rest::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    with {:ok, value, tail} <- APDU.decode_get_result(rest, :invalid_compact_response) do
      APDU.finish(value, tail, :invalid_compact_response)
    end
  end

  def get_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_compact_response)

  @doc "Decodes and matches a CompactGetResponseNormalList (0xC5 0x02) APDU."
  @spec get_list_response(binary(), 0..63) ::
          {:ok, {:compact_list, [get_result()]}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def get_list_response(<<0xC5, 2, response_piid, rest::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    with {:ok, results, tail} <- decode_get_results(rest) do
      APDU.finish({:compact_list, results}, tail, :invalid_compact_response)
    end
  end

  def get_list_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_compact_response)

  @doc """
  Decodes and matches a CompactGetResponseRecord (0xC5 0x03) APDU.
  Requires `column_count` (the number of columns requested in the RCSD).
  """
  @spec get_record_response(binary(), 0..63, non_neg_integer()) ::
          {:ok, {:compact_record, compact_record()}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def get_record_response(<<0xC5, 3, response_piid, rest::binary>>, piid, column_count)
      when (response_piid &&& 0xBF) == piid and is_integer(column_count) and column_count >= 0 do
    with {:ok, body, tail} <- decode_compact_record(rest, column_count) do
      APDU.finish({:compact_record, body}, tail, :invalid_compact_response)
    end
  end

  def get_record_response(binary, piid, _column_count),
    do: APDU.error_response(binary, piid, :invalid_compact_response)

  @doc "Encodes a COMPACT-SET Normal (0x46 0x01) APDU."
  @spec encode_set_request(0..63, <<_::32>>, term(), APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_set_request(piid, oad, value, time_tag \\ nil) do
    with {:ok, <<0x06, rest::binary>>} <- Set.encode_request(piid, oad, value, time_tag) do
      {:ok, <<0x46, rest::binary>>}
    end
  end

  @doc "Encodes a COMPACT-SET NormalList (0x46 0x02) APDU."
  @spec encode_set_list_request(0..63, [{<<_::32>>, term()}], APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_set_list_request(piid, items, time_tag \\ nil) do
    with {:ok, <<0x06, rest::binary>>} <- Set.encode_list_request(piid, items, time_tag) do
      {:ok, <<0x46, rest::binary>>}
    end
  end

  @doc "Decodes and matches a CompactSetResponseNormal (0xC6 0x01) APDU."
  @spec set_response(binary(), 0..63) ::
          {:ok, {:dar, byte()}, APDU.metadata()} | {:error, atom()} | :unmatched
  def set_response(<<0xC6, 1, response_piid, dar, tail::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    APDU.finish({:dar, dar}, tail, :invalid_compact_response)
  end

  def set_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_compact_response)

  @doc "Decodes and matches a CompactSetResponseNormalList (0xC6 0x02) APDU."
  @spec set_list_response(binary(), 0..63) ::
          {:ok, {:compact_set_list, [{:dar, byte()}]}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def set_list_response(<<0xC6, 2, response_piid, rest::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    with {:ok, dars, tail} <- decode_dars(rest) do
      APDU.finish({:compact_set_list, dars}, tail, :invalid_compact_response)
    end
  end

  def set_list_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_compact_response)

  @doc "Encodes a CompactProxyGetRequestNormal (0x49 0x01) APDU."
  @spec encode_proxy_get_request(0..63, 0..65_535, binary(), [<<_::32>>], APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_proxy_get_request(piid, timeout, tsa, oads, time_tag \\ nil)

  def encode_proxy_get_request(piid, timeout, tsa, [_ | _] = oads, time_tag)
      when piid in 0..63 and timeout in 0..65_535 and is_binary(tsa) and byte_size(tsa) in 2..17 do
    if Enum.all?(oads, &match?(<<_::32>>, &1)) and length(oads) <= 0xFFFFFFFF do
      with {:ok, tag} <- APDU.encode_time_tag(time_tag) do
        {:ok,
         IO.iodata_to_binary([
           <<0x49, 1, piid, timeout::16>>,
           Data.encode_length(byte_size(tsa)),
           tsa,
           Data.encode_length(length(oads)),
           oads,
           tag
         ])}
      end
    else
      {:error, :invalid_compact_request}
    end
  end

  def encode_proxy_get_request(_, _, _, _, _), do: {:error, :invalid_compact_request}

  @doc "Decodes and matches a CompactProxyGetResponseNormal (0xC9 0x01) APDU."
  @spec proxy_get_response(binary(), 0..63) ::
          {:ok, {:compact_proxy_get, [get_result()]}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def proxy_get_response(<<0xC9, 1, response_piid, rest::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    with {:ok, results, tail} <- decode_get_results(rest) do
      APDU.finish({:compact_proxy_get, results}, tail, :invalid_compact_response)
    end
  end

  def proxy_get_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_compact_response)

  @doc "Encodes a CompactProxyGetRequestRecord (0x49 0x02) APDU."
  @spec encode_proxy_get_record_request(
          0..63,
          0..65_535,
          binary(),
          <<_::32>>,
          term(),
          list(),
          APDU.time_tag()
        ) :: {:ok, binary()} | {:error, atom()}
  def encode_proxy_get_record_request(piid, timeout, tsa, oad, rsd, rcsd, time_tag \\ nil)

  def encode_proxy_get_record_request(piid, timeout, tsa, <<_::32>> = oad, rsd, rcsd, time_tag)
      when piid in 0..63 and timeout in 0..65_535 and is_binary(tsa) and
             byte_size(tsa) in 2..17 and is_list(rcsd) do
    with {:ok, rsd_bin} <- Data.encode_rsd(rsd),
         {:ok, rcsd_bin} <- Data.encode_rcsd(rcsd),
         {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok,
       IO.iodata_to_binary([
         <<0x49, 2, piid, timeout::16>>,
         Data.encode_length(byte_size(tsa)),
         tsa,
         oad,
         rsd_bin,
         rcsd_bin,
         tag
       ])}
    else
      _ -> {:error, :invalid_compact_request}
    end
  end

  def encode_proxy_get_record_request(_, _, _, _, _, _, _), do: {:error, :invalid_compact_request}

  @doc "Decodes and matches a CompactProxyGetResponseRecord (0xC9 0x02) APDU."
  @spec proxy_get_record_response(binary(), 0..63, non_neg_integer()) ::
          {:ok, {:compact_proxy_record, compact_record()}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def proxy_get_record_response(<<0xC9, 2, response_piid, rest::binary>>, piid, column_count)
      when (response_piid &&& 0xBF) == piid and is_integer(column_count) and column_count >= 0 do
    with {:ok, body, tail} <- decode_compact_record(rest, column_count) do
      APDU.finish({:compact_proxy_record, body}, tail, :invalid_compact_response)
    end
  end

  def proxy_get_record_response(binary, piid, _column_count),
    do: APDU.error_response(binary, piid, :invalid_compact_response)

  @doc "Encodes a CompactProxySetRequest (0x49 0x03) APDU."
  @spec encode_proxy_set_request(
          0..63,
          0..65_535,
          binary(),
          [{<<_::32>>, term()}],
          APDU.time_tag()
        ) :: {:ok, binary()} | {:error, atom()}
  def encode_proxy_set_request(piid, timeout, tsa, items, time_tag \\ nil) do
    encode_compact_proxy_items(3, piid, timeout, tsa, items, &encode_od_value/1, time_tag)
  end

  @doc "Decodes and matches a CompactProxySetResponse (0xC9 0x03) APDU."
  @spec proxy_set_response(binary(), 0..63) ::
          {:ok, {:compact_proxy_set, [{:dar, byte()}]}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def proxy_set_response(<<0xC9, 3, response_piid, rest::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    with {:ok, dars, tail} <- decode_dars(rest) do
      APDU.finish({:compact_proxy_set, dars}, tail, :invalid_compact_response)
    end
  end

  def proxy_set_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_compact_response)

  @doc "Encodes a CompactProxySetThenGetRequest (0x49 0x04) APDU."
  @spec encode_proxy_set_then_get_request(
          0..63,
          0..65_535,
          binary(),
          [{<<_::32>>, term(), <<_::32>>, byte()}],
          APDU.time_tag()
        ) :: {:ok, binary()} | {:error, atom()}
  def encode_proxy_set_then_get_request(piid, timeout, tsa, items, time_tag \\ nil) do
    encode_compact_proxy_items(4, piid, timeout, tsa, items, &encode_then_get/1, time_tag)
  end

  @doc "Decodes and matches a CompactProxySetThenGetResponse (0xC9 0x04) APDU."
  @spec proxy_set_then_get_response(binary(), 0..63) ::
          {:ok, {:compact_proxy_set_then_get, [{{:dar, byte()}, get_result()}]}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def proxy_set_then_get_response(<<0xC9, 4, response_piid, rest::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    with {:ok, count, rest} <- Data.length_prefix(rest),
         {:ok, items, tail} <- decode_set_then_get_pairs(rest, count, []) do
      APDU.finish({:compact_proxy_set_then_get, items}, tail, :invalid_compact_response)
    else
      _ -> {:error, :invalid_compact_response}
    end
  end

  def proxy_set_then_get_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_compact_response)

  @doc "Encodes a CompactProxyActionRequest (0x49 0x05) APDU."
  @spec encode_proxy_action_request(
          0..63,
          0..65_535,
          binary(),
          [{<<_::32>>, term()}],
          APDU.time_tag()
        ) :: {:ok, binary()} | {:error, atom()}
  def encode_proxy_action_request(piid, timeout, tsa, items, time_tag \\ nil) do
    encode_compact_proxy_items(5, piid, timeout, tsa, items, &encode_od_value/1, time_tag)
  end

  @doc "Decodes and matches a CompactProxyActionResponse (0xC9 0x05) APDU."
  @spec proxy_action_response(binary(), 0..63) ::
          {:ok, {:compact_proxy_action, [{:action, byte(), {:data, term()} | nil}]},
           APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def proxy_action_response(<<0xC9, 5, response_piid, rest::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    with {:ok, count, rest} <- Data.length_prefix(rest),
         {:ok, items, tail} <- decode_action_entries(rest, count, []) do
      APDU.finish({:compact_proxy_action, items}, tail, :invalid_compact_response)
    else
      _ -> {:error, :invalid_compact_response}
    end
  end

  def proxy_action_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_compact_response)

  @doc "Encodes a CompactProxyActionThenGetRequest (0x49 0x06) APDU."
  @spec encode_proxy_action_then_get_request(
          0..63,
          0..65_535,
          binary(),
          [{<<_::32>>, term(), <<_::32>>, byte()}],
          APDU.time_tag()
        ) :: {:ok, binary()} | {:error, atom()}
  def encode_proxy_action_then_get_request(piid, timeout, tsa, items, time_tag \\ nil) do
    encode_compact_proxy_items(6, piid, timeout, tsa, items, &encode_then_get/1, time_tag)
  end

  @doc "Decodes and matches a CompactProxyActionThenGetResponse (0xC9 0x06) APDU."
  @spec proxy_action_then_get_response(binary(), 0..63) ::
          {:ok,
           {:compact_proxy_action_then_get,
            [{{:action, byte(), {:data, term()} | nil}, get_result()}]}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def proxy_action_then_get_response(<<0xC9, 6, response_piid, rest::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    with {:ok, count, rest} <- Data.length_prefix(rest),
         {:ok, items, tail} <- decode_action_then_get_pairs(rest, count, []) do
      APDU.finish({:compact_proxy_action_then_get, items}, tail, :invalid_compact_response)
    else
      _ -> {:error, :invalid_compact_response}
    end
  end

  def proxy_action_then_get_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_compact_response)

  defp encode_compact_proxy_items(sub, piid, timeout, tsa, [_ | _] = items, encoder, time_tag)
       when piid in 0..63 and timeout in 0..65_535 and is_binary(tsa) and byte_size(tsa) in 2..17 do
    with {:ok, parts, count} <- encode_list(items, encoder, [], 0),
         {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok,
       IO.iodata_to_binary([
         <<0x49, sub, piid, timeout::16>>,
         Data.encode_length(byte_size(tsa)),
         tsa,
         Data.encode_length(count),
         parts,
         tag
       ])}
    end
  end

  defp encode_compact_proxy_items(_, _, _, _, _, _, _), do: {:error, :invalid_compact_request}

  defp encode_list([], _fun, acc, count), do: {:ok, Enum.reverse(acc), count}

  defp encode_list([item | rest], fun, acc, count) when count < 0xFFFFFFFF do
    with {:ok, bin} <- fun.(item) do
      encode_list(rest, fun, [bin | acc], count + 1)
    end
  end

  defp encode_od_value({<<_::32>> = od, val}) do
    case Data.encode(val) do
      {:ok, bin} -> {:ok, [od, bin]}
      {:error, _} -> {:error, :invalid_compact_request}
    end
  end

  defp encode_od_value(_), do: {:error, :invalid_compact_request}

  defp encode_then_get({<<_::32>> = od, val, <<_::32>> = read_oad, delay}) when delay in 0..255 do
    case Data.encode(val) do
      {:ok, bin} -> {:ok, [od, bin, read_oad, delay]}
      {:error, _} -> {:error, :invalid_compact_request}
    end
  end

  defp encode_then_get(_), do: {:error, :invalid_compact_request}

  defp decode_get_results(binary) do
    case Data.length_prefix(binary) do
      {:ok, count, rest} -> read_get_results(rest, count, [])
      _ -> {:error, :invalid_compact_response}
    end
  end

  defp read_get_results(rest, 0, acc), do: {:ok, Enum.reverse(acc), rest}

  defp read_get_results(binary, count, acc) do
    with {:ok, res, tail} <- APDU.decode_get_result(binary, :invalid_compact_response) do
      read_get_results(tail, count - 1, [res | acc])
    end
  end

  defp decode_compact_record(<<0, dar, tail::binary>>, _cols), do: {:ok, {:dar, dar}, tail}

  defp decode_compact_record(<<1, rest::binary>>, cols) do
    with {:ok, row_count, rest} <- Data.length_prefix(rest),
         {:ok, rows, tail} <- decode_rows(rest, row_count, cols, []) do
      {:ok, {:rows, rows}, tail}
    else
      _ -> {:error, :invalid_compact_response}
    end
  end

  defp decode_compact_record(_, _), do: {:error, :invalid_compact_response}

  defp decode_rows(rest, 0, _cols, acc), do: {:ok, Enum.reverse(acc), rest}

  defp decode_rows(binary, count, cols, acc) do
    with {:ok, row, tail} <- decode_cells(binary, cols, []) do
      decode_rows(tail, count - 1, cols, [row | acc])
    end
  end

  defp decode_cells(rest, 0, acc), do: {:ok, Enum.reverse(acc), rest}

  defp decode_cells(binary, count, acc) do
    case Data.decode(binary) do
      {:ok, val, tail} -> decode_cells(tail, count - 1, [val | acc])
      {:error, _} -> {:error, :invalid_compact_response}
    end
  end

  defp decode_dars(binary) do
    with {:ok, count, rest} <- Data.length_prefix(binary),
         true <- count <= byte_size(rest) do
      {bytes, tail} = :erlang.split_binary(rest, count)
      {:ok, for(<<dar <- bytes>>, do: {:dar, dar}), tail}
    else
      _ -> {:error, :invalid_compact_response}
    end
  end

  defp decode_set_then_get_pairs(rest, 0, acc), do: {:ok, Enum.reverse(acc), rest}

  defp decode_set_then_get_pairs(<<dar, rest::binary>>, count, acc) do
    with {:ok, get_res, tail} <- APDU.decode_get_result(rest, :invalid_compact_response) do
      decode_set_then_get_pairs(tail, count - 1, [{{:dar, dar}, get_res} | acc])
    end
  end

  defp decode_set_then_get_pairs(_, _, _), do: {:error, :invalid_compact_response}

  defp decode_action_entries(rest, 0, acc), do: {:ok, Enum.reverse(acc), rest}

  defp decode_action_entries(<<dar, rest::binary>>, count, acc) do
    with {:ok, opt_data, tail} <- decode_optional_data(rest) do
      decode_action_entries(tail, count - 1, [{:action, dar, opt_data} | acc])
    end
  end

  defp decode_action_entries(_, _, _), do: {:error, :invalid_compact_response}

  defp decode_action_then_get_pairs(rest, 0, acc), do: {:ok, Enum.reverse(acc), rest}

  defp decode_action_then_get_pairs(<<dar, rest::binary>>, count, acc) do
    with {:ok, opt_data, tail} <- decode_optional_data(rest),
         {:ok, get_res, tail} <- APDU.decode_get_result(tail, :invalid_compact_response) do
      decode_action_then_get_pairs(tail, count - 1, [{{:action, dar, opt_data}, get_res} | acc])
    end
  end

  defp decode_action_then_get_pairs(_, _, _), do: {:error, :invalid_compact_response}

  defp decode_optional_data(<<0, rest::binary>>), do: {:ok, nil, rest}

  defp decode_optional_data(<<1, rest::binary>>) do
    case Data.decode(rest) do
      {:ok, val, tail} -> {:ok, {:data, val}, tail}
      {:error, _} -> {:error, :invalid_compact_response}
    end
  end

  defp decode_optional_data(_), do: {:error, :invalid_compact_response}
end
