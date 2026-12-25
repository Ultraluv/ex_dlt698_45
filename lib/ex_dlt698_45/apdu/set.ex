defmodule ExDlt69845.APDU.Set do
  @moduledoc """
  Codec for DL/T 698.45 SET-RequestNormal (0x06 0x01), SET-RequestNormalList (0x06 0x02),
  and their responses.
  """
  import Bitwise
  alias ExDlt69845.APDU
  alias ExDlt69845.APDU.Data

  @doc "Encodes a SET-RequestNormal APDU."
  @spec encode_request(0..63, <<_::32>>, term(), APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_request(piid, oad, value, time_tag \\ nil)

  def encode_request(piid, <<_::32>> = oad, value, time_tag) when piid in 0..63 do
    with {:ok, encoded} <- Data.encode(value),
         {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok, <<0x06, 0x01, piid, oad::binary, encoded::binary, tag::binary>>}
    end
  end

  def encode_request(_, _, _, _), do: {:error, :invalid_set_request}

  @doc "Encodes a SET-RequestNormalList APDU."
  @spec encode_list_request(0..63, [{<<_::32>>, term()}], APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_list_request(piid, items, time_tag \\ nil)

  def encode_list_request(piid, [_ | _] = items, time_tag) when piid in 0..63 do
    with {:ok, encoded_items, count} <- encode_items(items, [], 0),
         {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok,
       IO.iodata_to_binary([
         <<0x06, 0x02, piid>>,
         Data.encode_length(count),
         encoded_items,
         tag
       ])}
    end
  end

  def encode_list_request(_, _, _), do: {:error, :invalid_set_request}

  @doc "Encodes a SET-ThenGetNormalList (0x06 0x03) APDU."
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
         <<0x06, 0x03, piid>>,
         Data.encode_length(count),
         encoded_items,
         tag
       ])}
    end
  end

  def encode_then_get_request(_, _, _), do: {:error, :invalid_set_request}

  @doc "Decodes and matches a SET-ThenGetNormalList response (0x86 0x03)."
  @spec then_get_response(binary(), 0..63, [{<<_::32>>, <<_::32>>}]) ::
          {:ok,
           {:then_get_list,
            [{<<_::32>>, {:dar, byte()}, <<_::32>>, {:data, term()} | {:dar, byte()}}]},
           APDU.metadata()}
          | {:error, atom()}
          | :unmatched
  def then_get_response(<<0x86, 0x03, response_piid, rest::binary>>, piid, pairs)
      when (response_piid &&& 0xBF) == piid and is_list(pairs) do
    with {:ok, count, results} <- Data.length_prefix(rest),
         true <- count == length(pairs),
         {:ok, values, tail} <- decode_then_get_items(results, pairs, []) do
      APDU.finish({:then_get_list, values}, tail, :invalid_set_response)
    else
      false -> :unmatched
      error -> error
    end
  end

  def then_get_response(binary, piid, _pairs),
    do: APDU.error_response(binary, piid, :invalid_set_response)

  @doc false
  def response(
        <<0x86, 0x01, response_piid, response_oad::binary-size(4), dar, tail::binary>>,
        piid,
        oad
      )
      when (response_piid &&& 0xBF) == piid and response_oad == oad do
    APDU.finish({:dar, dar}, tail, :invalid_set_response)
  end

  def response(<<0x86, 0x02, response_piid, rest::binary>>, piid, oads)
      when (response_piid &&& 0xBF) == piid and is_list(oads) do
    with {:ok, count, results} <- Data.length_prefix(rest),
         true <- count == length(oads),
         {:ok, values, tail} <- decode_items(results, oads, []) do
      APDU.finish({:list, values}, tail, :invalid_set_response)
    else
      false -> :unmatched
      error -> error
    end
  end

  def response(binary, piid, _query),
    do: APDU.error_response(binary, piid, :invalid_set_response)

  defp encode_items([], acc, count), do: {:ok, Enum.reverse(acc), count}

  defp encode_items([{<<_::32>> = oad, value} | rest], acc, count) when count < 0xFFFFFFFF do
    with {:ok, encoded} <- Data.encode(value) do
      encode_items(rest, [[oad, encoded] | acc], count + 1)
    end
  end

  defp encode_items(_, _, _), do: {:error, :invalid_set_request}

  defp decode_items(rest, [], values), do: {:ok, Enum.reverse(values), rest}

  defp decode_items(<<oad::binary-size(4), dar, rest::binary>>, [oad | remaining], values) do
    decode_items(rest, remaining, [{oad, {:dar, dar}} | values])
  end

  defp decode_items(<<_::32, _, _::binary>>, _, _), do: :unmatched
  defp decode_items(_, _, _), do: {:error, :invalid_set_response}

  defp encode_then_get_items([], acc, count), do: {:ok, Enum.reverse(acc), count}

  defp encode_then_get_items(
         [{<<_::32>> = set_oad, value, <<_::32>> = read_oad, delay} | rest],
         acc,
         count
       )
       when delay in 0..255 and count < 0xFFFFFFFF do
    with {:ok, encoded} <- Data.encode(value) do
      encode_then_get_items(rest, [[set_oad, encoded, read_oad, delay] | acc], count + 1)
    end
  end

  defp encode_then_get_items(_, _, _), do: {:error, :invalid_set_request}

  defp decode_then_get_items(rest, [], acc), do: {:ok, Enum.reverse(acc), rest}

  defp decode_then_get_items(
         <<set_oad::binary-size(4), dar, read_oad::binary-size(4), rest::binary>>,
         [{set_oad, read_oad} | remaining],
         acc
       ) do
    with {:ok, read_result, rest} <- APDU.decode_get_result(rest, :invalid_set_response) do
      decode_then_get_items(
        rest,
        remaining,
        [{set_oad, {:dar, dar}, read_oad, read_result} | acc]
      )
    end
  end

  defp decode_then_get_items(<<_::32, _, _::32, _::binary>>, _, _), do: :unmatched
  defp decode_then_get_items(_, _, _), do: {:error, :invalid_set_response}
end
