defmodule ExDlt69845.Codec.V2017 do
  @moduledoc false
  import Bitwise
  alias ExDlt69845.Codec.Fields
  alias ExDlt69845.Frame
  alias ExDlt69845.Frame.Fragment

  def valid_control?(control), do: (control &&& 0x14) == 0 and (control &&& 7) in [1, 3]

  def encode(%Frame{management: nil, pubsub: nil} = frame) do
    with {:ok, header} <- Fields.encode_address(frame.address, 2017),
         {:ok, pdu} <- encode_pdu(frame.control, frame.fragment, frame.payload) do
      {:ok, header, pdu}
    end
  end

  def encode(_), do: {:error, :invalid_frame_options}

  def decode(control, header, pdu) do
    with {:ok, address, <<>>} <- Fields.decode_address(header, 2017),
         {:ok, fragment, payload} <- decode_pdu(control, pdu) do
      {:ok,
       %Frame{
         version: 2017,
         control: control,
         address: address,
         fragment: fragment,
         payload: payload
       }}
    end
  end

  defp encode_pdu(control, nil, payload) when (control &&& 0x20) == 0, do: {:ok, payload}

  defp encode_pdu(control, %Fragment{type: type} = fragment, payload)
       when (control &&& 0x20) != 0 and (type != :ack or payload == <<>>) do
    with {:ok, encoded} <- Fields.encode_fragment(fragment) do
      {:ok, encoded <> payload}
    end
  end

  defp encode_pdu(_, _, _), do: {:error, :invalid_fragment}

  defp decode_pdu(control, pdu) when (control &&& 0x20) == 0, do: {:ok, nil, pdu}

  defp decode_pdu(_, pdu) do
    case Fields.decode_fragment(pdu) do
      {:ok, %Fragment{type: :ack}, payload} when payload != <<>> ->
        {:error, :invalid_fragment}

      result ->
        result
    end
  end
end
