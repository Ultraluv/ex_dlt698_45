defmodule ExDlt69845.APDU.Get do
  @moduledoc """
  Codec for DL/T 698.45 GET services:
  Normal (0x05 0x01), NormalList (0x05 0x02), Record (0x05 0x03),
  RecordList (0x05 0x04), Next (0x05 0x05), and MD5 (0x05 0x06).
  """
  import Bitwise
  alias ExDlt69845.APDU
  alias ExDlt69845.APDU.Data

  @type record_spec :: {<<_::32>>, term(), list()}
  @type next_response :: %{
          last?: boolean(),
          block: 0..65_535,
          result:
            {:dar, byte()}
            | {:normals, [APDU.normal_item()]}
            | {:records, [APDU.record_result()]}
        }

  @doc "Encodes a GetRequestNormal (0x05 0x01) or GetRequestNormalList (0x05 0x02) APDU."
  @spec request(0..63, <<_::32>> | [<<_::32>>]) :: binary()
  def request(piid, oad) when is_binary(oad), do: <<5, 1, piid, oad::binary, 0>>

  def request(piid, oads) when is_list(oads) do
    IO.iodata_to_binary([<<5, 2, piid>>, Data.encode_length(length(oads)), oads, <<0>>])
  end

  @doc "Encodes a GetRequestNormal (0x05 0x01) APDU with optional TimeTag."
  @spec encode_request(0..63, <<_::32>>, APDU.time_tag()) :: {:ok, binary()} | {:error, atom()}
  def encode_request(piid, oad, time_tag \\ nil)

  def encode_request(piid, <<_::32>> = oad, time_tag) when piid in 0..63 do
    with {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok, <<5, 1, piid, oad::binary, tag::binary>>}
    end
  end

  def encode_request(_, _, _), do: {:error, :invalid_get_request}

  @doc "Encodes a GetRequestNormalList (0x05 0x02) APDU with optional TimeTag."
  @spec encode_list_request(0..63, [<<_::32>>], APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_list_request(piid, oads, time_tag \\ nil)

  def encode_list_request(piid, [_ | _] = oads, time_tag) when piid in 0..63 do
    if Enum.all?(oads, &match?(<<_::32>>, &1)) and length(oads) <= 0xFFFFFFFF do
      with {:ok, tag} <- APDU.encode_time_tag(time_tag) do
        {:ok, IO.iodata_to_binary([<<5, 2, piid>>, Data.encode_length(length(oads)), oads, tag])}
      end
    else
      {:error, :invalid_get_request}
    end
  end

  def encode_list_request(_, _, _), do: {:error, :invalid_get_request}

  @doc "Encodes a GetRequestRecord (0x05 0x03) APDU."
  @spec encode_record_request(0..63, <<_::32>>, term(), list(), APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_record_request(piid, oad, rsd, rcsd, time_tag \\ nil)

  def encode_record_request(piid, <<_::32>> = oad, rsd, rcsd, time_tag)
      when piid in 0..63 and is_list(rcsd) do
    with {:ok, rsd_bin} <- Data.encode_rsd(rsd),
         {:ok, rcsd_bin} <- Data.encode_rcsd(rcsd),
         {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok, IO.iodata_to_binary([<<5, 3, piid>>, oad, rsd_bin, rcsd_bin, tag])}
    end
  end

  def encode_record_request(_, _, _, _, _), do: {:error, :invalid_get_request}

  @doc "Encodes a GetRequestRecordList (0x05 0x04) APDU."
  @spec encode_record_list_request(0..63, [record_spec()], APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_record_list_request(piid, specs, time_tag \\ nil)

  def encode_record_list_request(piid, [_ | _] = specs, time_tag) when piid in 0..63 do
    with {:ok, parts, count} <- encode_record_specs(specs, [], 0),
         {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok, IO.iodata_to_binary([<<5, 4, piid>>, Data.encode_length(count), parts, tag])}
    end
  end

  def encode_record_list_request(_, _, _), do: {:error, :invalid_get_request}

  @doc "Encodes a GetRequestNext (0x05 0x05) APDU."
  @spec encode_next_request(0..63, 0..65_535, APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_next_request(piid, block_number, time_tag \\ nil)

  def encode_next_request(piid, block_number, time_tag)
      when piid in 0..63 and block_number in 0..65_535 do
    with {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok, <<5, 5, piid, block_number::16, tag::binary>>}
    end
  end

  def encode_next_request(_, _, _), do: {:error, :invalid_get_request}

  @doc "Encodes a GetRequestMD5 (0x05 0x06) APDU."
  @spec encode_md5_request(0..63, <<_::32>>, APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_md5_request(piid, oad, time_tag \\ nil)

  def encode_md5_request(piid, <<_::32>> = oad, time_tag) when piid in 0..63 do
    with {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok, <<5, 6, piid, oad::binary, tag::binary>>}
    end
  end

  def encode_md5_request(_, _, _), do: {:error, :invalid_get_request}

  @doc false
  def response(
        <<0x85, 1, response_piid, response_oad::binary-size(4), result::binary>>,
        piid,
        oad
      )
      when (response_piid &&& 0xBF) == piid and response_oad == oad do
    with {:ok, value, tail} <- APDU.decode_get_result(result, :invalid_get_response) do
      APDU.finish(value, tail, :invalid_get_response)
    end
  end

  def response(<<0x85, 2, response_piid, result::binary>>, piid, oads)
      when (response_piid &&& 0xBF) == piid and is_list(oads) do
    with {:ok, count, results} <- Data.length_prefix(result),
         true <- count == length(oads),
         {:ok, values, tail} <- decode_items(results, oads, []) do
      APDU.finish({:list, values}, tail, :invalid_get_response)
    else
      false -> :unmatched
      error -> error
    end
  end

  def response(binary, piid, _query),
    do: APDU.error_response(binary, piid, :invalid_get_response)

  @doc "Decodes and matches a GetResponseRecord (0x85 0x03) APDU."
  @spec record_response(binary(), 0..63, <<_::32>>) ::
          {:ok, {:record, APDU.record_result()}, APDU.metadata()} | {:error, atom()} | :unmatched
  def record_response(
        <<0x85, 3, response_piid, response_oad::binary-size(4), _::binary>> = binary,
        piid,
        oad
      )
      when (response_piid &&& 0xBF) == piid and response_oad == oad do
    <<0x85, 3, _, body::binary>> = binary

    with {:ok, record, tail} <- APDU.decode_record_result(body, :invalid_get_response) do
      APDU.finish({:record, record}, tail, :invalid_get_response)
    end
  end

  def record_response(binary, piid, _oad),
    do: APDU.error_response(binary, piid, :invalid_get_response)

  @doc "Decodes and matches a GetResponseRecordList (0x85 0x04) APDU."
  @spec record_list_response(binary(), 0..63, [<<_::32>>]) ::
          {:ok, {:record_list, [APDU.record_result()]}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def record_list_response(<<0x85, 4, response_piid, rest::binary>>, piid, oads)
      when (response_piid &&& 0xBF) == piid and is_list(oads) do
    with {:ok, records, tail} <- APDU.decode_record_list(rest, :invalid_get_response),
         true <- Enum.map(records, & &1.oad) == oads do
      APDU.finish({:record_list, records}, tail, :invalid_get_response)
    else
      false -> :unmatched
      error -> error
    end
  end

  def record_list_response(binary, piid, _oads),
    do: APDU.error_response(binary, piid, :invalid_get_response)

  @doc "Decodes and matches a GetResponseNext (0x85 0x05) APDU."
  @spec next_response(binary(), 0..63) ::
          {:ok, {:next, next_response()}, APDU.metadata()} | {:error, atom()} | :unmatched
  def next_response(
        <<0x85, 5, response_piid, last_flag, block::16, rest::binary>>,
        piid
      )
      when (response_piid &&& 0xBF) == piid and last_flag in 0..1 do
    with {:ok, body, tail} <- decode_next_body(rest) do
      APDU.finish(
        {:next, %{last?: last_flag == 1, block: block, result: body}},
        tail,
        :invalid_get_response
      )
    end
  end

  def next_response(binary, piid),
    do: APDU.error_response(binary, piid, :invalid_get_response)

  @doc "Decodes and matches a GetResponseMD5 (0x85 0x06) APDU."
  @spec md5_response(binary(), 0..63, <<_::32>>) ::
          {:ok, {:md5, binary()} | {:dar, byte()}, APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def md5_response(
        <<0x85, 6, response_piid, response_oad::binary-size(4), rest::binary>>,
        piid,
        oad
      )
      when (response_piid &&& 0xBF) == piid and response_oad == oad do
    case rest do
      <<0, dar, tail::binary>> ->
        APDU.finish({:dar, dar}, tail, :invalid_get_response)

      <<1, data::binary>> ->
        with {:ok, len, rest} <- Data.length_prefix(data),
             true <- len <= byte_size(rest) do
          {digest, tail} = :erlang.split_binary(rest, len)
          APDU.finish({:md5, digest}, tail, :invalid_get_response)
        else
          _ -> {:error, :invalid_get_response}
        end

      _ ->
        {:error, :invalid_get_response}
    end
  end

  def md5_response(binary, piid, _oad),
    do: APDU.error_response(binary, piid, :invalid_get_response)

  defp encode_record_specs([], acc, count), do: {:ok, Enum.reverse(acc), count}

  defp encode_record_specs([{<<_::32>> = oad, rsd, rcsd} | rest], acc, count)
       when is_list(rcsd) and count < 0xFFFFFFFF do
    with {:ok, rsd_bin} <- Data.encode_rsd(rsd),
         {:ok, rcsd_bin} <- Data.encode_rcsd(rcsd) do
      encode_record_specs(rest, [[oad, rsd_bin, rcsd_bin] | acc], count + 1)
    end
  end

  defp encode_record_specs(_, _, _), do: {:error, :invalid_get_request}

  defp decode_next_body(<<0, dar, tail::binary>>), do: {:ok, {:dar, dar}, tail}

  defp decode_next_body(<<1, rest::binary>>) do
    with {:ok, normals, tail} <- APDU.decode_normal_list(rest, :invalid_get_response) do
      {:ok, {:normals, normals}, tail}
    end
  end

  defp decode_next_body(<<2, rest::binary>>) do
    with {:ok, records, tail} <- APDU.decode_record_list(rest, :invalid_get_response) do
      {:ok, {:records, records}, tail}
    end
  end

  defp decode_next_body(_), do: {:error, :invalid_get_response}

  defp decode_items(rest, [], values), do: {:ok, Enum.reverse(values), rest}

  defp decode_items(<<oad::binary-size(4), result::binary>>, [oad | remaining], values) do
    with {:ok, value, rest} <- APDU.decode_get_result(result, :invalid_get_response) do
      decode_items(rest, remaining, [{oad, value} | values])
    end
  end

  defp decode_items(<<_::32, _::binary>>, _, _), do: :unmatched
  defp decode_items(_, _, _), do: {:error, :invalid_get_response}
end
