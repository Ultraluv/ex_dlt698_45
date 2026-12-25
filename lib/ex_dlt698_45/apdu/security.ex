defmodule ExDlt69845.APDU.Security do
  @moduledoc """
  Outer codec for DL/T 698.45 SECURITY-Request (0x10) and SECURITY-Response (0x90).
  Cryptographic and ESAM operations are delegated to `ExDlt69845.SecurityProvider`.
  """
  alias ExDlt69845.APDU.Data

  @type sid :: {0..0xFFFFFFFF, binary()}
  @type request_body :: {:plaintext, binary()} | {:ciphertext, binary()}
  @type request_auth ::
          {:sid_mac, sid(), binary()}
          | {:rn, binary()}
          | {:rn_mac, binary(), binary()}
          | {:sid, sid()}
  @type request :: %{body: request_body(), auth: request_auth()}

  @type response_body :: {:plaintext, binary()} | {:ciphertext, binary()} | {:dar, byte()}
  @type response :: %{body: response_body(), mac: binary() | nil}

  @doc "Encodes a SECURITY-Request (0x10) APDU."
  @spec encode_request(request()) :: {:ok, binary()} | {:error, :invalid_security_request}
  def encode_request(%{body: body, auth: auth}) do
    with {:ok, encoded_body} <- encode_request_body(body),
         {:ok, encoded_auth} <- encode_request_auth(auth) do
      {:ok, IO.iodata_to_binary([0x10, encoded_body, encoded_auth])}
    end
  end

  def encode_request(_), do: {:error, :invalid_security_request}

  @doc "Decodes a SECURITY-Request (0x10) APDU."
  @spec decode_request(binary()) :: {:ok, request()} | {:error, :invalid_security_request}
  def decode_request(<<0x10, rest::binary>>) do
    with {:ok, body, rest} <- decode_request_body(rest),
         {:ok, auth, <<>>} <- decode_request_auth(rest) do
      {:ok, %{body: body, auth: auth}}
    else
      _ -> {:error, :invalid_security_request}
    end
  end

  def decode_request(binary) when is_binary(binary), do: {:error, :invalid_security_request}

  @doc "Encodes a SECURITY-Response (0x90) APDU."
  @spec encode_response(response()) :: {:ok, binary()} | {:error, :invalid_security_response}
  def encode_response(%{body: body, mac: mac}) do
    with {:ok, encoded_body} <- encode_response_body(body),
         {:ok, encoded_mac} <- encode_optional_mac(mac) do
      {:ok, IO.iodata_to_binary([0x90, encoded_body, encoded_mac])}
    end
  end

  def encode_response(_), do: {:error, :invalid_security_response}

  @doc "Decodes a SECURITY-Response (0x90) APDU."
  @spec decode_response(binary()) :: {:ok, response()} | {:error, :invalid_security_response}
  def decode_response(<<0x90, rest::binary>>) do
    with {:ok, body, rest} <- decode_response_body(rest),
         {:ok, mac, <<>>} <- decode_optional_mac(rest) do
      {:ok, %{body: body, mac: mac}}
    else
      _ -> {:error, :invalid_security_response}
    end
  end

  def decode_response(binary) when is_binary(binary), do: {:error, :invalid_security_response}

  defp encode_request_body({:plaintext, bytes})
       when is_binary(bytes) and byte_size(bytes) <= 0xFFFFFFFF,
       do: {:ok, [0, Data.encode_length(byte_size(bytes)), bytes]}

  defp encode_request_body({:ciphertext, bytes})
       when is_binary(bytes) and byte_size(bytes) <= 0xFFFFFFFF,
       do: {:ok, [1, Data.encode_length(byte_size(bytes)), bytes]}

  defp encode_request_body(_), do: {:error, :invalid_security_request}

  defp decode_request_body(<<0, rest::binary>>) do
    with {:ok, bytes, tail} <- read_octets(rest), do: {:ok, {:plaintext, bytes}, tail}
  end

  defp decode_request_body(<<1, rest::binary>>) do
    with {:ok, bytes, tail} <- read_octets(rest), do: {:ok, {:ciphertext, bytes}, tail}
  end

  defp decode_request_body(_), do: {:error, :invalid_security_request}

  defp encode_request_auth({:sid_mac, {indicator, add}, mac})
       when indicator in 0..0xFFFFFFFF and is_binary(add) and byte_size(add) <= 0xFFFFFFFF and
              is_binary(mac) and byte_size(mac) <= 0xFFFFFFFF do
    {:ok,
     [
       0,
       <<indicator::32>>,
       Data.encode_length(byte_size(add)),
       add,
       Data.encode_length(byte_size(mac)),
       mac
     ]}
  end

  defp encode_request_auth({:rn, rn}) when is_binary(rn) and byte_size(rn) <= 0xFFFFFFFF,
    do: {:ok, [1, Data.encode_length(byte_size(rn)), rn]}

  defp encode_request_auth({:rn_mac, rn, mac})
       when is_binary(rn) and byte_size(rn) <= 0xFFFFFFFF and is_binary(mac) and
              byte_size(mac) <= 0xFFFFFFFF do
    {:ok, [2, Data.encode_length(byte_size(rn)), rn, Data.encode_length(byte_size(mac)), mac]}
  end

  defp encode_request_auth({:sid, {indicator, add}})
       when indicator in 0..0xFFFFFFFF and is_binary(add) and byte_size(add) <= 0xFFFFFFFF do
    {:ok, [3, <<indicator::32>>, Data.encode_length(byte_size(add)), add]}
  end

  defp encode_request_auth(_), do: {:error, :invalid_security_request}

  defp decode_request_auth(<<0, indicator::32, rest::binary>>) do
    with {:ok, add, rest} <- read_octets(rest),
         {:ok, mac, tail} <- read_octets(rest) do
      {:ok, {:sid_mac, {indicator, add}, mac}, tail}
    end
  end

  defp decode_request_auth(<<1, rest::binary>>) do
    with {:ok, rn, tail} <- read_octets(rest), do: {:ok, {:rn, rn}, tail}
  end

  defp decode_request_auth(<<2, rest::binary>>) do
    with {:ok, rn, rest} <- read_octets(rest),
         {:ok, mac, tail} <- read_octets(rest) do
      {:ok, {:rn_mac, rn, mac}, tail}
    end
  end

  defp decode_request_auth(<<3, indicator::32, rest::binary>>) do
    with {:ok, add, tail} <- read_octets(rest), do: {:ok, {:sid, {indicator, add}}, tail}
  end

  defp decode_request_auth(_), do: {:error, :invalid_security_request}

  defp encode_response_body({:dar, code}) when code in 0..255, do: {:ok, <<2, code>>}

  defp encode_response_body(other) do
    case encode_request_body(other) do
      {:ok, bin} -> {:ok, bin}
      {:error, _} -> {:error, :invalid_security_response}
    end
  end

  defp decode_response_body(<<2, dar, tail::binary>>), do: {:ok, {:dar, dar}, tail}
  defp decode_response_body(binary), do: decode_request_body(binary)

  defp encode_optional_mac(nil), do: {:ok, <<0>>}

  defp encode_optional_mac(mac) when is_binary(mac) and byte_size(mac) <= 0xFFFFFFFF,
    do: {:ok, [1, 0, Data.encode_length(byte_size(mac)), mac]}

  defp encode_optional_mac(_), do: {:error, :invalid_security_response}

  defp decode_optional_mac(<<0, tail::binary>>), do: {:ok, nil, tail}

  defp decode_optional_mac(<<1, 0, rest::binary>>), do: read_octets(rest)

  defp decode_optional_mac(_), do: {:error, :invalid_security_response}

  defp read_octets(binary) do
    with {:ok, len, rest} <- Data.length_prefix(binary),
         true <- len <= byte_size(rest) do
      {bytes, tail} = :erlang.split_binary(rest, len)
      {:ok, bytes, tail}
    else
      _ -> {:error, :invalid_security}
    end
  end
end
