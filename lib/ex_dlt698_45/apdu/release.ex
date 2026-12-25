defmodule ExDlt69845.APDU.Release do
  @moduledoc """
  Codec for DL/T 698.45 RELEASE-Request (0x03), RELEASE-Response (0x83),
  and RELEASE-Notification (0x84).
  """
  import Bitwise
  alias ExDlt69845.APDU

  @type notification :: %{
          piid: 0..63,
          linked_time: <<_::56>>,
          server_time: <<_::56>>
        }

  @doc "Encodes a RELEASE-Request APDU."
  @spec encode_request(0..63, APDU.time_tag()) :: {:ok, binary()} | {:error, atom()}
  def encode_request(piid, time_tag \\ nil)

  def encode_request(piid, time_tag) when piid in 0..63 do
    with {:ok, tag} <- APDU.encode_time_tag(time_tag) do
      {:ok, <<0x03, piid, tag::binary>>}
    end
  end

  def encode_request(_, _), do: {:error, :invalid_release_request}

  @doc "Decodes a RELEASE-Notification (0x84) APDU."
  @spec decode_notification(binary()) ::
          {:ok, notification(), APDU.metadata()} | {:error, atom()}
  def decode_notification(
        <<0x84, piid_acd, linked_time::binary-size(7), server_time::binary-size(7), tail::binary>>
      ) do
    APDU.finish(
      %{
        piid: piid_acd &&& 0x3F,
        linked_time: linked_time,
        server_time: server_time
      },
      tail,
      :invalid_release_notification
    )
  end

  def decode_notification(binary) when is_binary(binary),
    do: {:error, :invalid_release_notification}

  @doc false
  def response(<<0x83, response_piid, result, tail::binary>>, piid)
      when (response_piid &&& 0xBF) == piid do
    APDU.finish({:release, result}, tail, :invalid_release_response)
  end

  def response(binary, piid), do: APDU.error_response(binary, piid, :invalid_release_response)
end
