defmodule ExDlt69845.APDU.Report do
  @moduledoc """
  Codec for DL/T 698.45 REPORT notifications (0x88) and client confirmations (0x08).
  """
  import Bitwise
  alias ExDlt69845.APDU
  alias ExDlt69845.APDU.Data

  @type notification ::
          {:list, 0..63, [APDU.normal_item()]}
          | {:record_list, 0..63, [APDU.record_result()]}
          | {:trans_data, 0..63, <<_::32>>, [binary()]}

  @doc "Decodes a ReportNotification (0x88 0x01 / 0x02 / 0x03) APDU."
  @spec decode_notification(binary()) ::
          {:ok, notification(), APDU.metadata()} | {:error, atom()}
  def decode_notification(<<0x88, 1, piid_acd, rest::binary>>) do
    with {:ok, items, tail} <- APDU.decode_normal_list(rest, :invalid_report_notification) do
      APDU.finish({:list, piid_acd &&& 0x3F, items}, tail, :invalid_report_notification)
    end
  end

  def decode_notification(<<0x88, 2, piid_acd, rest::binary>>) do
    with {:ok, records, tail} <- APDU.decode_record_list(rest, :invalid_report_notification) do
      APDU.finish({:record_list, piid_acd &&& 0x3F, records}, tail, :invalid_report_notification)
    end
  end

  def decode_notification(<<0x88, 3, piid_acd, oad::binary-size(4), rest::binary>>) do
    with {:ok, chunks, tail} <- decode_octet_list(rest) do
      APDU.finish(
        {:trans_data, piid_acd &&& 0x3F, oad, chunks},
        tail,
        :invalid_report_notification
      )
    end
  end

  def decode_notification(binary) when is_binary(binary),
    do: {:error, :invalid_report_notification}

  @doc "Encodes a ReportResponseList (0x08 0x01) confirmation."
  @spec encode_response_list(0..63, [<<_::32>>], APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_response_list(piid, oads, time_tag \\ nil)

  def encode_response_list(piid, oads, time_tag) when piid in 0..63 and is_list(oads) do
    encode_oad_response(1, piid, oads, time_tag)
  end

  def encode_response_list(_, _, _), do: {:error, :invalid_report_response}

  @doc "Encodes a ReportResponseRecordList (0x08 0x02) confirmation."
  @spec encode_response_record_list(0..63, [<<_::32>>], APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_response_record_list(piid, oads, time_tag \\ nil)

  def encode_response_record_list(piid, oads, time_tag) when piid in 0..63 and is_list(oads) do
    encode_oad_response(2, piid, oads, time_tag)
  end

  def encode_response_record_list(_, _, _), do: {:error, :invalid_report_response}

  @doc "Encodes a ReportResponseTransData (0x08 0x03) confirmation."
  @spec encode_response_trans_data(0..63, APDU.time_tag()) ::
          {:ok, binary()} | {:error, atom()}
  def encode_response_trans_data(piid, time_tag \\ nil)

  def encode_response_trans_data(piid, time_tag) when piid in 0..63 do
    with {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok, <<0x08, 3, piid, tag::binary>>}
    end
  end

  def encode_response_trans_data(_, _), do: {:error, :invalid_report_response}

  defp encode_oad_response(kind, piid, oads, time_tag) do
    if Enum.all?(oads, &match?(<<_::32>>, &1)) and length(oads) <= 0xFFFFFFFF do
      with {:ok, tag} <- APDU.encode_time_tag(time_tag) do
        {:ok,
         IO.iodata_to_binary([<<0x08, kind, piid>>, Data.encode_length(length(oads)), oads, tag])}
      end
    else
      {:error, :invalid_report_response}
    end
  end

  defp decode_octet_list(binary) do
    with {:ok, count, rest} <- Data.length_prefix(binary),
         true <- count <= byte_size(rest) do
      read_octets_list(rest, count, [])
    else
      _ -> {:error, :invalid_report_notification}
    end
  end

  defp read_octets_list(rest, 0, acc), do: {:ok, Enum.reverse(acc), rest}

  defp read_octets_list(binary, count, acc) do
    with {:ok, len, rest} <- Data.length_prefix(binary),
         true <- len <= byte_size(rest) do
      {chunk, tail} = :erlang.split_binary(rest, len)
      read_octets_list(tail, count - 1, [chunk | acc])
    else
      _ -> {:error, :invalid_report_notification}
    end
  end
end
