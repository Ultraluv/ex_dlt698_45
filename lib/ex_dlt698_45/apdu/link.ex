defmodule ExDlt69845.APDU.Link do
  @moduledoc """
  Codec for DL/T 698.45 LINK-Request (0x01) and LINK-Response (0x81).
  """
  import Bitwise
  alias ExDlt69845.APDU

  @type link_type :: :login | :heartbeat | :logout
  @type request :: %{
          piid: 0..63,
          type: link_type(),
          heartbeat: 0..65_535,
          request_time: <<_::80>>
        }
  @type response :: %{
          clock_trusted?: boolean(),
          result: 0..3,
          request_time: <<_::80>>,
          received_time: <<_::80>>,
          response_time: <<_::80>>
        }

  @types %{login: 0, heartbeat: 1, logout: 2}
  @type_names %{0 => :login, 1 => :heartbeat, 2 => :logout}

  @doc "Encodes a LINK-Request APDU."
  @spec encode_request(0..63, link_type(), 0..65_535, <<_::80>>) ::
          {:ok, binary()} | {:error, :invalid_link_request}
  def encode_request(piid, type, heartbeat, <<_::80>> = request_time)
      when piid in 0..63 and is_map_key(@types, type) and heartbeat in 0..65_535 do
    {:ok, <<0x01, piid, Map.fetch!(@types, type), heartbeat::16, request_time::binary>>}
  end

  def encode_request(_, _, _, _), do: {:error, :invalid_link_request}

  @doc "Decodes a LINK-Request APDU."
  @spec decode_request(binary()) :: {:ok, request()} | {:error, :invalid_link_request}
  def decode_request(<<0x01, piid_acd, type_code, heartbeat::16, request_time::binary-size(10)>>)
      when is_map_key(@type_names, type_code) do
    {:ok,
     %{
       piid: piid_acd &&& 0x3F,
       type: Map.fetch!(@type_names, type_code),
       heartbeat: heartbeat,
       request_time: request_time
     }}
  end

  def decode_request(binary) when is_binary(binary), do: {:error, :invalid_link_request}

  @doc "Encodes a LINK-Response APDU."
  @spec encode_response(0..63, response()) :: {:ok, binary()} | {:error, :invalid_link_response}
  def encode_response(piid, %{
        clock_trusted?: trusted?,
        result: code,
        request_time: <<_::80>> = req,
        received_time: <<_::80>> = recv,
        response_time: <<_::80>> = resp
      })
      when piid in 0..63 and is_boolean(trusted?) and code in 0..3 do
    flag = if trusted?, do: 0x80, else: 0
    {:ok, <<0x81, piid, flag ||| code, req::binary, recv::binary, resp::binary>>}
  end

  def encode_response(_, _), do: {:error, :invalid_link_response}

  @doc "Decodes a LINK-Response APDU."
  @spec decode_response(binary()) ::
          {:ok, {0..63, response()}} | {:error, :invalid_link_response}
  def decode_response(
        <<0x81, piid, result_byte, req::binary-size(10), recv::binary-size(10),
          resp::binary-size(10)>>
      )
      when (result_byte &&& 0x78) == 0 and (result_byte &&& 0x07) in 0..3 do
    {:ok,
     {piid &&& 0x3F,
      %{
        clock_trusted?: (result_byte &&& 0x80) != 0,
        result: result_byte &&& 0x07,
        request_time: req,
        received_time: recv,
        response_time: resp
      }}}
  end

  def decode_response(binary) when is_binary(binary), do: {:error, :invalid_link_response}

  @doc false
  def response(<<0x81, response_piid, _::binary>> = binary, piid)
      when (response_piid &&& 0xBF) == piid do
    with {:ok, {_piid, parsed}} <- decode_response(binary) do
      {:ok, {:link, parsed}, %{follow_report: nil, time_tag: nil}}
    end
  end

  def response(binary, piid), do: APDU.error_response(binary, piid, :invalid_link_response)
end
