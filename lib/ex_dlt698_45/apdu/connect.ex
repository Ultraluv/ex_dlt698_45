defmodule ExDlt69845.APDU.Connect do
  @moduledoc """
  Codec for DL/T 698.45 CONNECT-Request (0x02) and CONNECT-Response (0x82).
  """
  import Bitwise
  alias ExDlt69845.APDU
  alias ExDlt69845.APDU.Data

  @default_protocol_conformance :binary.copy(<<0xFF>>, 8)
  @default_function_conformance :binary.copy(<<0xFF>>, 16)

  @type security ::
          :null
          | {:password, binary()}
          | {:symmetry, binary(), binary()}
          | {:signature, binary(), binary()}

  @type factory_version :: %{
          vendor_code: <<_::32>>,
          software_version: <<_::32>>,
          software_date: <<_::48>>,
          hardware_version: <<_::32>>,
          hardware_date: <<_::48>>,
          vendor_extension: <<_::64>>
        }

  @type auth_info :: %{rn: binary(), signature: binary()} | nil

  @type connect_result :: %{
          factory_version: factory_version(),
          version: 0..65_535,
          protocol_conformance: <<_::64>>,
          function_conformance: <<_::128>>,
          max_send_frame: 0..65_535,
          max_receive_frame: 0..65_535,
          max_receive_window: byte(),
          max_apdu_size: 0..65_535,
          timeout: non_neg_integer(),
          result: byte(),
          auth_info: auth_info()
        }

  @doc "Encodes a CONNECT-Request APDU."
  @spec encode_request(0..63, keyword()) :: {:ok, binary()} | {:error, atom()}
  def encode_request(piid, opts \\ [])

  def encode_request(piid, opts) when piid in 0..63 and is_list(opts) do
    params = extract_params(opts)

    with :ok <- validate_params(params),
         {:ok, auth} <- encode_security(params.security),
         {:ok, tag} <- APDU.encode_time_tag(params.time_tag) do
      {:ok,
       IO.iodata_to_binary([
         <<0x02, piid, params.version::16, params.proto::binary, params.func::binary,
           params.max_send::16, params.max_recv::16, params.max_win, params.max_apdu::16,
           params.timeout::32>>,
         auth,
         tag
       ])}
    end
  end

  def encode_request(_, _), do: {:error, :invalid_connect_request}

  defp extract_params(opts) do
    %{
      version: Keyword.get(opts, :version, 0x0010),
      proto: Keyword.get(opts, :protocol_conformance, @default_protocol_conformance),
      func: Keyword.get(opts, :function_conformance, @default_function_conformance),
      max_send: Keyword.get(opts, :max_send_frame, 1024),
      max_recv: Keyword.get(opts, :max_receive_frame, 1024),
      max_win: Keyword.get(opts, :max_receive_window, 1),
      max_apdu: Keyword.get(opts, :max_apdu_size, 1024),
      timeout: Keyword.get(opts, :timeout, 100),
      security: Keyword.get(opts, :security, :null),
      time_tag: Keyword.get(opts, :time_tag, nil)
    }
  end

  defp validate_params(p) do
    if valid_sizes?(p) and valid_blobs?(p), do: :ok, else: {:error, :invalid_connect_request}
  end

  defp valid_sizes?(p) do
    p.version in 0..65_535 and p.max_send in 0..65_535 and p.max_recv in 0..65_535 and
      p.max_win in 0..255 and p.max_apdu in 0..65_535
  end

  defp valid_blobs?(p) do
    is_binary(p.proto) and byte_size(p.proto) == 8 and is_binary(p.func) and
      byte_size(p.func) == 16 and is_integer(p.timeout) and p.timeout in 0..0xFFFFFFFF
  end

  @doc "Decodes a CONNECT-Response APDU."
  @spec decode_response(binary()) ::
          {:ok, {0..63, connect_result(), APDU.metadata()}} | {:error, atom()}
  def decode_response(
        <<0x82, piid_acd, vendor::binary-size(4), sw_ver::binary-size(4), sw_date::binary-size(6),
          hw_ver::binary-size(4), hw_date::binary-size(6), ext::binary-size(8), version::16,
          proto::binary-size(8), func::binary-size(16), max_send::16, max_recv::16, max_win,
          max_apdu::16, timeout::32, result, rest::binary>>
      ) do
    with {:ok, auth_info, tail} <- decode_auth_info(rest),
         {:ok, parsed, metadata} <-
           APDU.finish(
             %{
               factory_version: %{
                 vendor_code: vendor,
                 software_version: sw_ver,
                 software_date: sw_date,
                 hardware_version: hw_ver,
                 hardware_date: hw_date,
                 vendor_extension: ext
               },
               version: version,
               protocol_conformance: proto,
               function_conformance: func,
               max_send_frame: max_send,
               max_receive_frame: max_recv,
               max_receive_window: max_win,
               max_apdu_size: max_apdu,
               timeout: timeout,
               result: result,
               auth_info: auth_info
             },
             tail,
             :invalid_connect_response
           ) do
      {:ok, {piid_acd &&& 0x3F, parsed, metadata}}
    end
  end

  def decode_response(binary) when is_binary(binary), do: {:error, :invalid_connect_response}

  @doc false
  def response(<<0x82, response_piid, _::binary>> = binary, piid)
      when (response_piid &&& 0xBF) == piid do
    with {:ok, {_piid, parsed, metadata}} <- decode_response(binary) do
      {:ok, {:connect, parsed}, metadata}
    end
  end

  def response(binary, piid), do: APDU.error_response(binary, piid, :invalid_connect_response)

  defp encode_security(:null), do: {:ok, <<0>>}

  defp encode_security({:password, pwd}) when is_binary(pwd) and byte_size(pwd) <= 0xFFFFFFFF,
    do: {:ok, [1, Data.encode_length(byte_size(pwd)), pwd]}

  defp encode_security({:symmetry, cipher, sig})
       when is_binary(cipher) and byte_size(cipher) <= 0xFFFFFFFF and is_binary(sig) and
              byte_size(sig) <= 0xFFFFFFFF do
    {:ok,
     [2, Data.encode_length(byte_size(cipher)), cipher, Data.encode_length(byte_size(sig)), sig]}
  end

  defp encode_security({:signature, cipher, sig})
       when is_binary(cipher) and byte_size(cipher) <= 0xFFFFFFFF and is_binary(sig) and
              byte_size(sig) <= 0xFFFFFFFF do
    {:ok,
     [3, Data.encode_length(byte_size(cipher)), cipher, Data.encode_length(byte_size(sig)), sig]}
  end

  defp encode_security(_), do: {:error, :invalid_connect_request}

  defp decode_auth_info(<<0, tail::binary>>), do: {:ok, nil, tail}

  defp decode_auth_info(<<1, rest::binary>>) do
    with {:ok, rn, rest} <- decode_octets(rest),
         {:ok, sig, tail} <- decode_octets(rest) do
      {:ok, %{rn: rn, signature: sig}, tail}
    end
  end

  defp decode_auth_info(_), do: {:error, :invalid_connect_response}

  defp decode_octets(binary) do
    with {:ok, len, rest} <- Data.length_prefix(binary),
         true <- len <= byte_size(rest) do
      {bytes, tail} = :erlang.split_binary(rest, len)
      {:ok, bytes, tail}
    else
      _ -> {:error, :invalid_connect_response}
    end
  end
end
