defmodule ExDlt69845.APDU do
  @moduledoc """
  Shared DL/T 698.45 APDU types and trailing-field helpers (`FollowReport`,
  `TimeTag`, `A-ResultNormal`, `A-ResultRecord`, and `ERROR-Response`).
  """
  alias ExDlt69845.APDU.Data

  @type time_tag :: %{sent_at: <<_::56>>, delay: {0..5, 0..65_535}} | nil
  @type normal_item :: {<<_::32>>, {:data, term()} | {:dar, byte()}}
  @type record_result :: %{
          oad: <<_::32>>,
          rcsd: list(),
          result: {:rows, [[term()]]} | {:dar, byte()}
        }
  @type follow_report :: [normal_item()] | {:records, [record_result()]} | nil
  @type metadata :: %{follow_report: follow_report(), time_tag: time_tag()}

  @spec encode_time_tag(time_tag()) :: {:ok, binary()} | {:error, :invalid_time_tag}
  def encode_time_tag(nil), do: {:ok, <<0>>}

  def encode_time_tag(%{sent_at: <<_::56>> = timestamp, delay: {unit, interval}})
      when unit in 0..5 and interval in 0..65_535 do
    {:ok, <<1, timestamp::binary, unit, interval::16>>}
  end

  def encode_time_tag(_), do: {:error, :invalid_time_tag}

  @spec decode_get_result(binary(), atom()) ::
          {:ok, {:data, term()} | {:dar, byte()}, binary()} | {:error, atom()}
  def decode_get_result(<<0, dar, tail::binary>>, _error), do: {:ok, {:dar, dar}, tail}

  def decode_get_result(<<1, data::binary>>, _error) do
    with {:ok, value, tail} <- Data.decode(data) do
      {:ok, {:data, value}, tail}
    end
  end

  def decode_get_result(_, error), do: {:error, error}

  @spec decode_normal_list(binary(), atom()) ::
          {:ok, [normal_item()], binary()} | {:error, atom()}
  def decode_normal_list(binary, error) do
    with {:ok, count, rest} <- Data.length_prefix(binary),
         true <- count <= div(byte_size(rest), 6) do
      decode_normal_items(rest, count, [], error)
    else
      _ -> {:error, error}
    end
  end

  @spec decode_record_result(binary(), atom()) ::
          {:ok, record_result(), binary()} | {:error, atom()}
  def decode_record_result(<<oad::binary-size(4), rest::binary>>, error) do
    with {:ok, rcsd, rest} <- Data.decode_rcsd(rest),
         {:ok, result, tail} <- decode_record_body(rest, length(rcsd), error) do
      {:ok, %{oad: oad, rcsd: rcsd, result: result}, tail}
    else
      {:error, :data_depth_limit} -> {:error, :data_depth_limit}
      _ -> {:error, error}
    end
  end

  def decode_record_result(_, error), do: {:error, error}

  @spec decode_record_list(binary(), atom()) ::
          {:ok, [record_result()], binary()} | {:error, atom()}
  def decode_record_list(binary, error) do
    with {:ok, count, rest} <- Data.length_prefix(binary),
         true <- count * 6 <= byte_size(rest) do
      decode_record_items(rest, count, [], error)
    else
      _ -> {:error, error}
    end
  end

  @spec finish(term(), binary(), atom()) :: {:ok, term(), metadata()} | {:error, atom()}
  def finish(result, tail, error) do
    with {:ok, report, tail} <- follow_report(tail, error),
         {:ok, time_tag} <- time_tag(tail, error) do
      {:ok, result, %{follow_report: report, time_tag: time_tag}}
    end
  end

  @spec error_response(binary(), 0..63, atom()) ::
          {:ok, {:remote_error, byte()}, metadata()} | {:error, atom()} | :unmatched
  def error_response(<<0xEE, piid, code, tail::binary>>, piid, error),
    do: finish({:remote_error, code}, tail, error)

  def error_response(_, _, _), do: :unmatched

  defp follow_report(<<0, rest::binary>>, _error), do: {:ok, nil, rest}

  defp follow_report(<<1, 1, rest::binary>>, error),
    do: decode_normal_list(rest, error)

  defp follow_report(<<1, 2, rest::binary>>, error) do
    with {:ok, records, tail} <- decode_record_list(rest, error) do
      {:ok, {:records, records}, tail}
    end
  end

  defp follow_report(_, error), do: {:error, error}

  defp decode_normal_items(rest, 0, items, _error), do: {:ok, Enum.reverse(items), rest}

  defp decode_normal_items(<<oad::binary-size(4), result::binary>>, count, items, error) do
    with {:ok, value, rest} <- decode_get_result(result, error) do
      decode_normal_items(rest, count - 1, [{oad, value} | items], error)
    end
  end

  defp decode_normal_items(_, _, _, error), do: {:error, error}

  defp decode_record_items(rest, 0, items, _error), do: {:ok, Enum.reverse(items), rest}

  defp decode_record_items(binary, count, items, error) do
    with {:ok, item, rest} <- decode_record_result(binary, error) do
      decode_record_items(rest, count - 1, [item | items], error)
    end
  end

  defp decode_record_body(<<0, dar, tail::binary>>, _cols, _error),
    do: {:ok, {:dar, dar}, tail}

  defp decode_record_body(<<1, rest::binary>>, cols, error) do
    with {:ok, row_count, rest} <- Data.length_prefix(rest),
         true <- row_count * cols <= byte_size(rest),
         {:ok, rows, tail} <- decode_rows(rest, row_count, cols, [], error) do
      {:ok, {:rows, rows}, tail}
    else
      {:error, :data_depth_limit} -> {:error, :data_depth_limit}
      _ -> {:error, error}
    end
  end

  defp decode_record_body(_, _, error), do: {:error, error}

  defp decode_rows(rest, 0, _cols, acc, _error), do: {:ok, Enum.reverse(acc), rest}

  defp decode_rows(binary, row_count, cols, acc, error) do
    with {:ok, row, rest} <- decode_row(binary, cols, [], error) do
      decode_rows(rest, row_count - 1, cols, [row | acc], error)
    end
  end

  defp decode_row(rest, 0, acc, _error), do: {:ok, Enum.reverse(acc), rest}

  defp decode_row(binary, cols, acc, error) do
    case Data.decode(binary) do
      {:ok, value, rest} -> decode_row(rest, cols - 1, [value | acc], error)
      {:error, :data_depth_limit} -> {:error, :data_depth_limit}
      {:error, _} -> {:error, error}
    end
  end

  defp time_tag(<<0>>, _error), do: {:ok, nil}

  defp time_tag(<<1, timestamp::binary-size(7), unit, interval::16>>, _error) when unit in 0..5,
    do: {:ok, %{sent_at: timestamp, delay: {unit, interval}}}

  defp time_tag(_, error), do: {:error, error}
end
