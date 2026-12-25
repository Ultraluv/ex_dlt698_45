defmodule ExDlt69845.APDU.Proxy do
  @moduledoc """
  Codec for all DL/T 698.45 PROXY services (`0x09 0x01`–`0x08` / `0x89 0x01`–`0x08`):

  * `[1]` `ProxyGetRequestList` / `ProxyGetResponseList`
  * `[2]` `ProxyGetRequestRecord` / `ProxyGetResponseRecord`
  * `[3]` `ProxySetRequestList` / `ProxySetResponseList`
  * `[4]` `ProxySetThenGetRequestList` / `ProxySetThenGetResponseList`
  * `[5]` `ProxyActionRequestList` / `ProxyActionResponseList`
  * `[6]` `ProxyActionThenGetRequestList` / `ProxyActionThenGetResponseList`
  * `[7]` `ProxyTransCommandRequest` / `ProxyTransCommandResponse`
  * `[8]` `ProxyInnerTransCommandRequest` / `ProxyInnerTransCommandResponse` (2026)
  """
  import Bitwise
  alias ExDlt69845.APDU
  alias ExDlt69845.APDU.Data

  @type proxy_get_target :: %{tsa: binary(), timeout: 0..65_535, oads: [<<_::32>>]}
  @type proxy_set_target :: %{tsa: binary(), timeout: 0..65_535, items: [{<<_::32>>, term()}]}
  @type proxy_then_get_target :: %{
          tsa: binary(),
          timeout: 0..65_535,
          items: [{<<_::32>>, term(), <<_::32>>, byte()}]
        }
  @type inner_command :: %{
          logical_address: byte(),
          frame_timeout_s: 0..65_535,
          byte_timeout_ms: 0..65_535,
          command: binary()
        }
  @type comdcb :: {byte(), byte(), byte(), byte(), byte()}

  @doc "Encodes a ProxyGetRequestList (0x09 0x01) APDU."
  @spec encode_get_list_request(0..63, 0..65_535, [proxy_get_target()], APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_get_list_request(piid, total_timeout, targets, time_tag \\ nil)

  def encode_get_list_request(piid, total_timeout, [_ | _] = targets, time_tag)
      when piid in 0..63 and total_timeout in 0..65_535 do
    with {:ok, parts, count} <- encode_targets(targets, &encode_oad_list/1, [], 0),
         {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok,
       IO.iodata_to_binary([
         <<0x09, 1, piid, total_timeout::16>>,
         Data.encode_length(count),
         parts,
         tag
       ])}
    end
  end

  def encode_get_list_request(_, _, _, _), do: {:error, :invalid_proxy_request}

  @doc "Decodes and matches a ProxyGetResponseList (0x89 0x01) APDU."
  @spec get_list_response(binary(), 0..63) ::
          {:ok, {:proxy_get_list, [{binary(), [APDU.normal_item()]}]}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def get_list_response(<<0x89, 1, response_piid, rest::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    decode_tsa_list_response(
      rest,
      :proxy_get_list,
      &APDU.decode_normal_list(&1, :invalid_proxy_response)
    )
  end

  def get_list_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_proxy_response)

  @doc "Encodes a ProxyGetRequestRecord (0x09 0x02) APDU."
  @spec encode_get_record_request(
          0..63,
          0..65_535,
          binary(),
          <<_::32>>,
          term(),
          list(),
          APDU.time_tag()
        ) :: {:ok, binary()} | {:error, atom()}
  def encode_get_record_request(piid, timeout, tsa, oad, rsd, rcsd, time_tag \\ nil)

  def encode_get_record_request(
        piid,
        timeout,
        tsa,
        <<_::32>> = oad,
        rsd,
        rcsd,
        time_tag
      )
      when piid in 0..63 and timeout in 0..65_535 and is_binary(tsa) and
             byte_size(tsa) in 2..17 and is_list(rcsd) do
    with {:ok, rsd_bin} <- Data.encode_rsd(rsd),
         {:ok, rcsd_bin} <- Data.encode_rcsd(rcsd),
         {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok,
       IO.iodata_to_binary([
         <<0x09, 2, piid, timeout::16>>,
         Data.encode_length(byte_size(tsa)),
         tsa,
         oad,
         rsd_bin,
         rcsd_bin,
         tag
       ])}
    else
      _ -> {:error, :invalid_proxy_request}
    end
  end

  def encode_get_record_request(_, _, _, _, _, _, _), do: {:error, :invalid_proxy_request}

  @doc "Decodes and matches a ProxyGetResponseRecord (0x89 0x02) APDU."
  @spec get_record_response(binary(), 0..63) ::
          {:ok, {:proxy_get_record, {binary(), APDU.record_result()}}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def get_record_response(<<0x89, 2, response_piid, rest::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    with {:ok, tsa, rest} <- decode_tsa(rest),
         {:ok, record, tail} <- APDU.decode_record_result(rest, :invalid_proxy_response) do
      APDU.finish({:proxy_get_record, {tsa, record}}, tail, :invalid_proxy_response)
    else
      _ -> {:error, :invalid_proxy_response}
    end
  end

  def get_record_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_proxy_response)

  @doc "Encodes a ProxySetRequestList (0x09 0x03) APDU."
  @spec encode_set_list_request(0..63, 0..65_535, [proxy_set_target()], APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_set_list_request(piid, total_timeout, targets, time_tag \\ nil)

  def encode_set_list_request(piid, total_timeout, [_ | _] = targets, time_tag)
      when piid in 0..63 and total_timeout in 0..65_535 do
    encode_multi_target_request(
      3,
      piid,
      total_timeout,
      targets,
      &encode_od_value_items/1,
      time_tag
    )
  end

  def encode_set_list_request(_, _, _, _), do: {:error, :invalid_proxy_request}

  @doc "Decodes and matches a ProxySetResponseList (0x89 0x03) APDU."
  @spec set_list_response(binary(), 0..63) ::
          {:ok, {:proxy_set_list, [{binary(), [{<<_::32>>, {:dar, byte()}}]}]}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def set_list_response(<<0x89, 3, response_piid, rest::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    decode_tsa_list_response(rest, :proxy_set_list, &decode_oad_dar_list/1)
  end

  def set_list_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_proxy_response)

  @doc "Encodes a ProxySetThenGetRequestList (0x09 0x04) APDU."
  @spec encode_set_then_get_list_request(
          0..63,
          0..65_535,
          [proxy_then_get_target()],
          APDU.time_tag()
        ) :: {:ok, binary()} | {:error, atom()}
  def encode_set_then_get_list_request(piid, total_timeout, targets, time_tag \\ nil)

  def encode_set_then_get_list_request(piid, total_timeout, [_ | _] = targets, time_tag)
      when piid in 0..63 and total_timeout in 0..65_535 do
    encode_multi_target_request(
      4,
      piid,
      total_timeout,
      targets,
      &encode_then_get_items/1,
      time_tag
    )
  end

  def encode_set_then_get_list_request(_, _, _, _), do: {:error, :invalid_proxy_request}

  @doc "Decodes and matches a ProxySetThenGetResponseList (0x89 0x04) APDU."
  @spec set_then_get_list_response(binary(), 0..63) ::
          {:ok, {:proxy_set_then_get_list, list()}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def set_then_get_list_response(<<0x89, 4, response_piid, rest::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    decode_tsa_list_response(rest, :proxy_set_then_get_list, &decode_set_then_get_items/1)
  end

  def set_then_get_list_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_proxy_response)

  @doc "Encodes a ProxyActionRequestList (0x09 0x05) APDU."
  @spec encode_action_list_request(0..63, 0..65_535, [proxy_set_target()], APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_action_list_request(piid, total_timeout, targets, time_tag \\ nil)

  def encode_action_list_request(piid, total_timeout, [_ | _] = targets, time_tag)
      when piid in 0..63 and total_timeout in 0..65_535 do
    encode_multi_target_request(
      5,
      piid,
      total_timeout,
      targets,
      &encode_od_value_items/1,
      time_tag
    )
  end

  def encode_action_list_request(_, _, _, _), do: {:error, :invalid_proxy_request}

  @doc "Decodes and matches a ProxyActionResponseList (0x89 0x05) APDU."
  @spec action_list_response(binary(), 0..63) ::
          {:ok, {:proxy_action_list, list()}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def action_list_response(<<0x89, 5, response_piid, rest::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    decode_tsa_list_response(rest, :proxy_action_list, &decode_action_items/1)
  end

  def action_list_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_proxy_response)

  @doc "Encodes a ProxyActionThenGetRequestList (0x09 0x06) APDU."
  @spec encode_action_then_get_list_request(
          0..63,
          0..65_535,
          [proxy_then_get_target()],
          APDU.time_tag()
        ) :: {:ok, binary()} | {:error, atom()}
  def encode_action_then_get_list_request(piid, total_timeout, targets, time_tag \\ nil)

  def encode_action_then_get_list_request(piid, total_timeout, [_ | _] = targets, time_tag)
      when piid in 0..63 and total_timeout in 0..65_535 do
    encode_multi_target_request(
      6,
      piid,
      total_timeout,
      targets,
      &encode_then_get_items/1,
      time_tag
    )
  end

  def encode_action_then_get_list_request(_, _, _, _), do: {:error, :invalid_proxy_request}

  @doc "Decodes and matches a ProxyActionThenGetResponseList (0x89 0x06) APDU."
  @spec action_then_get_list_response(binary(), 0..63) ::
          {:ok, {:proxy_action_then_get_list, list()}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def action_then_get_list_response(<<0x89, 6, response_piid, rest::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    decode_tsa_list_response(rest, :proxy_action_then_get_list, &decode_action_then_get_items/1)
  end

  def action_then_get_list_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_proxy_response)

  @doc "Encodes a ProxyTransCommandRequest (0x09 0x07) APDU."
  @spec encode_trans_command_request(
          0..63,
          <<_::32>>,
          comdcb(),
          0..65_535,
          0..65_535,
          binary(),
          APDU.time_tag()
        ) :: {:ok, binary()} | {:error, atom()}
  def encode_trans_command_request(
        piid,
        port_oad,
        comdcb,
        frame_timeout_s,
        byte_timeout_ms,
        command,
        time_tag \\ nil
      )

  def encode_trans_command_request(
        piid,
        <<_::32>> = port_oad,
        comdcb,
        frame_timeout_s,
        byte_timeout_ms,
        command,
        time_tag
      )
      when piid in 0..63 and frame_timeout_s in 0..65_535 and byte_timeout_ms in 0..65_535 and
             is_binary(command) and byte_size(command) <= 0xFFFFFFFF do
    with {:ok, comdcb_bin} <- encode_comdcb(comdcb),
         {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok,
       IO.iodata_to_binary([
         <<0x09, 7, piid, port_oad::binary, comdcb_bin::binary, frame_timeout_s::16,
           byte_timeout_ms::16>>,
         Data.encode_length(byte_size(command)),
         command,
         tag
       ])}
    end
  end

  def encode_trans_command_request(_, _, _, _, _, _, _), do: {:error, :invalid_proxy_request}

  @doc "Decodes and matches a ProxyTransCommandResponse (0x89 0x07) APDU."
  @spec trans_command_response(binary(), 0..63, <<_::32>>) ::
          {:ok, {:trans_data, binary()} | {:dar, byte()}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def trans_command_response(
        <<0x89, 7, response_piid, response_oad::binary-size(4), rest::binary>>,
        piid,
        port_oad
      )
      when (response_piid &&& 0xBF) == piid and response_oad == port_oad do
    with {:ok, result, tail} <- decode_trans_choice(rest) do
      APDU.finish(result, tail, :invalid_proxy_response)
    end
  end

  def trans_command_response(binary, piid, _port_oad),
    do: APDU.error_response(binary, piid, :invalid_proxy_response)

  @doc "Encodes a ProxyInnerTransCommandRequest (0x09 0x08, DL/T 698.45—2026) APDU."
  @spec encode_inner_trans_command_request(0..63, [inner_command()], APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_inner_trans_command_request(piid, commands, time_tag \\ nil)

  def encode_inner_trans_command_request(piid, [_ | _] = commands, time_tag)
      when piid in 0..63 do
    with {:ok, parts, count} <- encode_inner_commands(commands, [], 0),
         {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok, IO.iodata_to_binary([<<0x09, 8, piid>>, Data.encode_length(count), parts, tag])}
    end
  end

  def encode_inner_trans_command_request(_, _, _), do: {:error, :invalid_proxy_request}

  @doc "Decodes and matches a ProxyInnerTransCommandResponse (0x89 0x08) APDU."
  @spec inner_trans_command_response(binary(), 0..63) ::
          {:ok, {:proxy_inner_trans, [{byte(), {:trans_data, binary()} | {:dar, byte()}}]},
           APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def inner_trans_command_response(<<0x89, 8, response_piid, rest::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    with {:ok, count, rest} <- Data.length_prefix(rest),
         {:ok, results, tail} <- decode_inner_results(rest, count, []) do
      APDU.finish({:proxy_inner_trans, results}, tail, :invalid_proxy_response)
    else
      _ -> {:error, :invalid_proxy_response}
    end
  end

  def inner_trans_command_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_proxy_response)

  defp encode_multi_target_request(sub, piid, total_timeout, targets, item_encoder, time_tag) do
    with {:ok, parts, count} <- encode_item_targets(targets, item_encoder, [], 0),
         {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok,
       IO.iodata_to_binary([
         <<0x09, sub, piid, total_timeout::16>>,
         Data.encode_length(count),
         parts,
         tag
       ])}
    end
  end

  defp encode_targets([], _encoder, acc, count), do: {:ok, Enum.reverse(acc), count}

  defp encode_targets(
         [%{tsa: tsa, timeout: timeout, oads: oads} | rest],
         encoder,
         acc,
         count
       )
       when is_binary(tsa) and byte_size(tsa) in 2..17 and timeout in 0..65_535 and
              count < 0xFFFFFFFF do
    with {:ok, encoded_oads} <- encoder.(oads) do
      entry = [Data.encode_length(byte_size(tsa)), tsa, <<timeout::16>>, encoded_oads]
      encode_targets(rest, encoder, [entry | acc], count + 1)
    end
  end

  defp encode_targets(_, _, _, _), do: {:error, :invalid_proxy_request}

  defp encode_item_targets([], _encoder, acc, count), do: {:ok, Enum.reverse(acc), count}

  defp encode_item_targets(
         [%{tsa: tsa, timeout: timeout, items: items} | rest],
         encoder,
         acc,
         count
       )
       when is_binary(tsa) and byte_size(tsa) in 2..17 and timeout in 0..65_535 and
              count < 0xFFFFFFFF do
    with {:ok, encoded_items} <- encoder.(items) do
      entry = [Data.encode_length(byte_size(tsa)), tsa, <<timeout::16>>, encoded_items]
      encode_item_targets(rest, encoder, [entry | acc], count + 1)
    end
  end

  defp encode_item_targets(_, _, _, _), do: {:error, :invalid_proxy_request}

  defp encode_oad_list([_ | _] = oads) do
    if Enum.all?(oads, &match?(<<_::32>>, &1)) and length(oads) <= 0xFFFFFFFF do
      {:ok, [Data.encode_length(length(oads)), oads]}
    else
      {:error, :invalid_proxy_request}
    end
  end

  defp encode_oad_list(_), do: {:error, :invalid_proxy_request}

  defp encode_od_value_items([_ | _] = items) do
    encode_list_entries(items, &encode_od_value/1, [], 0)
  end

  defp encode_od_value_items(_), do: {:error, :invalid_proxy_request}

  defp encode_od_value({<<_::32>> = od, value}) do
    case Data.encode(value) do
      {:ok, bin} -> {:ok, [od, bin]}
      {:error, _} -> {:error, :invalid_proxy_request}
    end
  end

  defp encode_od_value(_), do: {:error, :invalid_proxy_request}

  defp encode_then_get_items([_ | _] = items) do
    encode_list_entries(items, &encode_then_get_entry/1, [], 0)
  end

  defp encode_then_get_items(_), do: {:error, :invalid_proxy_request}

  defp encode_then_get_entry({<<_::32>> = write_od, value, <<_::32>> = read_oad, delay})
       when delay in 0..255 do
    case Data.encode(value) do
      {:ok, bin} -> {:ok, [write_od, bin, read_oad, delay]}
      {:error, _} -> {:error, :invalid_proxy_request}
    end
  end

  defp encode_then_get_entry(_), do: {:error, :invalid_proxy_request}

  defp encode_list_entries([], _fun, acc, count),
    do: {:ok, [Data.encode_length(count), Enum.reverse(acc)]}

  defp encode_list_entries([entry | rest], fun, acc, count) when count < 0xFFFFFFFF do
    with {:ok, bin} <- fun.(entry) do
      encode_list_entries(rest, fun, [bin | acc], count + 1)
    end
  end

  defp encode_inner_commands([], acc, count), do: {:ok, Enum.reverse(acc), count}

  defp encode_inner_commands(
         [
           %{
             logical_address: logical,
             frame_timeout_s: frame_to,
             byte_timeout_ms: byte_to,
             command: cmd
           }
           | rest
         ],
         acc,
         count
       )
       when logical in 0..255 and frame_to in 0..65_535 and byte_to in 0..65_535 and
              is_binary(cmd) and byte_size(cmd) <= 0xFFFFFFFF and count < 0xFFFFFFFF do
    entry = [<<logical, frame_to::16, byte_to::16>>, Data.encode_length(byte_size(cmd)), cmd]
    encode_inner_commands(rest, [entry | acc], count + 1)
  end

  defp encode_inner_commands(_, _, _), do: {:error, :invalid_proxy_request}

  defp encode_comdcb({baud, parity, data_bits, stop_bits, flow})
       when baud in 0..255 and parity in 0..255 and data_bits in 0..255 and stop_bits in 0..255 and
              flow in 0..255 do
    {:ok, <<baud, parity, data_bits, stop_bits, flow>>}
  end

  defp encode_comdcb(_), do: {:error, :invalid_proxy_request}

  defp decode_tsa_list_response(rest, tag, item_decoder) do
    with {:ok, count, rest} <- Data.length_prefix(rest),
         {:ok, items, tail} <- decode_tsa_entries(rest, count, item_decoder, []) do
      APDU.finish({tag, items}, tail, :invalid_proxy_response)
    else
      _ -> {:error, :invalid_proxy_response}
    end
  end

  defp decode_tsa_entries(rest, 0, _decoder, acc), do: {:ok, Enum.reverse(acc), rest}

  defp decode_tsa_entries(binary, count, decoder, acc) do
    with {:ok, tsa, rest} <- decode_tsa(binary),
         {:ok, items, rest} <- decoder.(rest) do
      decode_tsa_entries(rest, count - 1, decoder, [{tsa, items} | acc])
    end
  end

  defp decode_tsa(binary) do
    with {:ok, len, rest} <- Data.length_prefix(binary),
         true <- len in 2..17 and len <= byte_size(rest) do
      {tsa, tail} = :erlang.split_binary(rest, len)
      {:ok, tsa, tail}
    else
      _ -> {:error, :invalid_proxy_response}
    end
  end

  defp decode_oad_dar_list(binary) do
    with {:ok, count, rest} <- Data.length_prefix(binary) do
      decode_oad_dars(rest, count, [])
    end
  end

  defp decode_oad_dars(rest, 0, acc), do: {:ok, Enum.reverse(acc), rest}

  defp decode_oad_dars(<<oad::binary-size(4), dar, rest::binary>>, count, acc) do
    decode_oad_dars(rest, count - 1, [{oad, {:dar, dar}} | acc])
  end

  defp decode_oad_dars(_, _, _), do: {:error, :invalid_proxy_response}

  defp decode_set_then_get_items(binary) do
    with {:ok, count, rest} <- Data.length_prefix(binary) do
      decode_set_then_get_entries(rest, count, [])
    end
  end

  defp decode_set_then_get_entries(rest, 0, acc), do: {:ok, Enum.reverse(acc), rest}

  defp decode_set_then_get_entries(
         <<set_oad::binary-size(4), dar, read_oad::binary-size(4), rest::binary>>,
         count,
         acc
       ) do
    with {:ok, get_res, tail} <- APDU.decode_get_result(rest, :invalid_proxy_response) do
      decode_set_then_get_entries(tail, count - 1, [
        {set_oad, {:dar, dar}, read_oad, get_res} | acc
      ])
    end
  end

  defp decode_set_then_get_entries(_, _, _), do: {:error, :invalid_proxy_response}

  defp decode_action_items(binary) do
    with {:ok, count, rest} <- Data.length_prefix(binary) do
      decode_action_entries(rest, count, [])
    end
  end

  defp decode_action_entries(rest, 0, acc), do: {:ok, Enum.reverse(acc), rest}

  defp decode_action_entries(<<omd::binary-size(4), dar, rest::binary>>, count, acc) do
    with {:ok, opt_data, tail} <- decode_optional_data(rest) do
      decode_action_entries(tail, count - 1, [{omd, {:action, dar, opt_data}} | acc])
    end
  end

  defp decode_action_entries(_, _, _), do: {:error, :invalid_proxy_response}

  defp decode_action_then_get_items(binary) do
    with {:ok, count, rest} <- Data.length_prefix(binary) do
      decode_action_then_get_entries(rest, count, [])
    end
  end

  defp decode_action_then_get_entries(rest, 0, acc), do: {:ok, Enum.reverse(acc), rest}

  defp decode_action_then_get_entries(<<omd::binary-size(4), dar, rest::binary>>, count, acc) do
    with {:ok, opt_data, after_opt} <- decode_optional_data(rest),
         <<read_oad::binary-size(4), tail::binary>> <- after_opt,
         {:ok, get_res, tail} <- APDU.decode_get_result(tail, :invalid_proxy_response) do
      entry = {omd, {:action, dar, opt_data}, read_oad, get_res}
      decode_action_then_get_entries(tail, count - 1, [entry | acc])
    else
      _ -> {:error, :invalid_proxy_response}
    end
  end

  defp decode_action_then_get_entries(_, _, _), do: {:error, :invalid_proxy_response}

  defp decode_optional_data(<<0, rest::binary>>), do: {:ok, nil, rest}

  defp decode_optional_data(<<1, rest::binary>>) do
    case Data.decode(rest) do
      {:ok, value, tail} -> {:ok, {:data, value}, tail}
      {:error, _} -> {:error, :invalid_proxy_response}
    end
  end

  defp decode_optional_data(_), do: {:error, :invalid_proxy_response}

  defp decode_trans_choice(<<0, dar, tail::binary>>), do: {:ok, {:dar, dar}, tail}

  defp decode_trans_choice(<<1, data::binary>>) do
    with {:ok, len, rest} <- Data.length_prefix(data),
         true <- len <= byte_size(rest) do
      {bytes, tail} = :erlang.split_binary(rest, len)
      {:ok, {:trans_data, bytes}, tail}
    else
      _ -> {:error, :invalid_proxy_response}
    end
  end

  defp decode_trans_choice(_), do: {:error, :invalid_proxy_response}

  defp decode_inner_results(rest, 0, acc), do: {:ok, Enum.reverse(acc), rest}

  defp decode_inner_results(<<logical, rest::binary>>, count, acc) do
    with {:ok, res, tail} <- decode_trans_choice(rest) do
      decode_inner_results(tail, count - 1, [{logical, res} | acc])
    end
  end

  defp decode_inner_results(_, _, _), do: {:error, :invalid_proxy_response}
end
