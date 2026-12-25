defmodule ExDlt69845.APDU.Action do
  @moduledoc """
  Codec for DL/T 698.45 ACTION-RequestNormal (0x07 0x01), ACTION-RequestNormalList (0x07 0x02),
  and their responses.
  """
  import Bitwise
  alias ExDlt69845.APDU
  alias ExDlt69845.APDU.Data

  @type optional_data :: {:data, term()} | nil
  @type action_result :: {:action, byte(), optional_data()}

  @doc "Encodes an ACTION-RequestNormal APDU."
  @spec encode_request(0..63, <<_::32>>, term(), APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_request(piid, omd, param, time_tag \\ nil)

  def encode_request(piid, <<_::32>> = omd, param, time_tag) when piid in 0..63 do
    with {:ok, encoded} <- Data.encode(param),
         {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok, <<0x07, 0x01, piid, omd::binary, encoded::binary, tag::binary>>}
    end
  end

  def encode_request(_, _, _, _), do: {:error, :invalid_action_request}

  @doc "Encodes an ACTION-RequestNormalList APDU."
  @spec encode_list_request(0..63, [{<<_::32>>, term()}], APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_list_request(piid, items, time_tag \\ nil)

  def encode_list_request(piid, [_ | _] = items, time_tag) when piid in 0..63 do
    with {:ok, encoded_items, count} <- encode_items(items, [], 0),
         {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok,
       IO.iodata_to_binary([
         <<0x07, 0x02, piid>>,
         Data.encode_length(count),
         encoded_items,
         tag
       ])}
    end
  end

  def encode_list_request(_, _, _), do: {:error, :invalid_action_request}

  @doc "Encodes an ACTION-ThenGetNormalList (0x07 0x03) APDU."
  @spec encode_then_get_request(
          0..63,
          [{<<_::32>>, term(), <<_::32>>, byte()}],
          APDU.time_tag()
        ) :: {:ok, binary()} | {:error, atom()}
  def encode_then_get_request(piid, items, time_tag \\ nil)

  def encode_then_get_request(piid, [_ | _] = items, time_tag) when piid in 0..63 do
    with {:ok, encoded_items, count} <- encode_then_get_items(items, [], 0),
         {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok,
       IO.iodata_to_binary([
         <<0x07, 0x03, piid>>,
         Data.encode_length(count),
         encoded_items,
         tag
       ])}
    end
  end

  def encode_then_get_request(_, _, _), do: {:error, :invalid_action_request}

  @doc "Decodes and matches an ACTION-ThenGetNormalList response (0x87 0x03)."
  @spec then_get_response(binary(), 0..63, [{<<_::32>>, <<_::32>>}]) ::
          {:ok,
           {:then_get_list,
            [{<<_::32>>, action_result(), <<_::32>>, {:data, term()} | {:dar, byte()}}]},
           APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def then_get_response(<<0x87, 0x03, response_piid, rest::binary>>, piid, pairs)
      when (response_piid &&& 0xBF) == piid and is_list(pairs) do
    with {:ok, count, results} <- Data.length_prefix(rest),
         true <- count == length(pairs),
         {:ok, values, tail} <- decode_then_get_items(results, pairs, []) do
      APDU.finish({:then_get_list, values}, tail, :invalid_action_response)
    else
      false -> :unmatched
      error -> error
    end
  end

  def then_get_response(binary, piid, _pairs),
    do: APDU.error_response(binary, piid, :invalid_action_response)

  @doc false
  def response(
        <<0x87, 0x01, response_piid, response_omd::binary-size(4), dar, rest::binary>>,
        piid,
        omd
      )
      when (response_piid &&& 0xBF) == piid and response_omd == omd do
    with {:ok, data, tail} <- decode_optional_data(rest) do
      APDU.finish({:action, dar, data}, tail, :invalid_action_response)
    end
  end

  def response(<<0x87, 0x02, response_piid, rest::binary>>, piid, omds)
      when (response_piid &&& 0xBF) == piid and is_list(omds) do
    with {:ok, count, results} <- Data.length_prefix(rest),
         true <- count == length(omds),
         {:ok, values, tail} <- decode_items(results, omds, []) do
      APDU.finish({:list, values}, tail, :invalid_action_response)
    else
      false -> :unmatched
      error -> error
    end
  end

  def response(binary, piid, _query),
    do: APDU.error_response(binary, piid, :invalid_action_response)

  defp encode_items([], acc, count), do: {:ok, Enum.reverse(acc), count}

  defp encode_items([{<<_::32>> = omd, param} | rest], acc, count) when count < 0xFFFFFFFF do
    with {:ok, encoded} <- Data.encode(param) do
      encode_items(rest, [[omd, encoded] | acc], count + 1)
    end
  end

  defp encode_items(_, _, _), do: {:error, :invalid_action_request}

  defp decode_items(rest, [], values), do: {:ok, Enum.reverse(values), rest}

  defp decode_items(<<omd::binary-size(4), dar, rest::binary>>, [omd | remaining], values) do
    with {:ok, data, rest} <- decode_optional_data(rest) do
      decode_items(rest, remaining, [{omd, {:action, dar, data}} | values])
    end
  end

  defp decode_items(<<_::32, _, _::binary>>, _, _), do: :unmatched
  defp decode_items(_, _, _), do: {:error, :invalid_action_response}

  defp decode_optional_data(<<0, tail::binary>>), do: {:ok, nil, tail}

  defp decode_optional_data(<<1, data::binary>>) do
    with {:ok, value, tail} <- Data.decode(data) do
      {:ok, {:data, value}, tail}
    end
  end

  defp decode_optional_data(_), do: {:error, :invalid_action_response}

  defp encode_then_get_items([], acc, count), do: {:ok, Enum.reverse(acc), count}

  defp encode_then_get_items(
         [{<<_::32>> = omd, param, <<_::32>> = read_oad, delay} | rest],
         acc,
         count
       )
       when delay in 0..255 and count < 0xFFFFFFFF do
    with {:ok, encoded} <- Data.encode(param) do
      encode_then_get_items(rest, [[omd, encoded, read_oad, delay] | acc], count + 1)
    end
  end

  defp encode_then_get_items(_, _, _), do: {:error, :invalid_action_request}

  defp decode_then_get_items(rest, [], acc), do: {:ok, Enum.reverse(acc), rest}

  defp decode_then_get_items(
         <<omd::binary-size(4), dar, rest::binary>>,
         [{omd, read_oad} | remaining],
         acc
       ) do
    with {:ok, opt_data, <<^read_oad::binary-size(4), rest::binary>>} <-
           decode_optional_data(rest),
         {:ok, read_result, rest} <- APDU.decode_get_result(rest, :invalid_action_response) do
      decode_then_get_items(
        rest,
        remaining,
        [{omd, {:action, dar, opt_data}, read_oad, read_result} | acc]
      )
    else
      {:ok, _, <<_::32, _::binary>>} -> :unmatched
      error -> error
    end
  end

  defp decode_then_get_items(<<_::32, _, _::binary>>, _, _), do: :unmatched
  defp decode_then_get_items(_, _, _), do: {:error, :invalid_action_response}
end
