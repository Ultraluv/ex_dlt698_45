defmodule ExDlt69845 do
  @moduledoc """
  DL/T 698.45—2017 and DL/T 698.45—2026 communication library.

  Use `ExDlt69845.Connection` to send and receive frames over a byte transport,
  or `ExDlt69845.Client` to exchange 2017 and 2026 application services.
  See `ExDlt69845.Telemetry` for instrumentation.
  """

  alias ExDlt69845.{Codec, Frame, Query}

  @doc "Encodes a frame as a binary starting at 0x68 and ending at 0x16."
  @spec encode_frame(Frame.t()) :: {:ok, binary()} | {:error, atom()}
  defdelegate encode_frame(frame), to: Codec, as: :encode

  @doc "Decodes one complete binary frame, accepting leading 0xFE preamble bytes."
  @spec decode_frame(binary()) :: {:ok, Frame.t()} | {:error, atom()}
  defdelegate decode_frame(binary), to: Codec, as: :decode

  @doc "Looks up standard OAD metadata."
  @spec info(binary() | non_neg_integer() | String.t()) ::
          {:ok, ExDlt69845.ObjectId.Info.t()} | {:error, :unknown_oad}
  defdelegate info(oad), to: Query

  @doc "Searches standard OAD entries by keyword."
  @spec search(String.t()) :: [map()]
  defdelegate search(keyword), to: Query

  @doc "Decodes and prints a human-readable breakdown of a hex or binary frame."
  @spec inspect_frame(binary() | String.t()) :: {:ok, Frame.t()} | {:error, atom()}
  defdelegate inspect_frame(input), to: Query
end
