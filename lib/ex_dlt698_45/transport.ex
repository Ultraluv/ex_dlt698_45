defmodule ExDlt69845.Transport do
  @moduledoc """
  Byte transport for a single-owner link. A read returns a nonempty chunk
  with arbitrary boundaries. Timeout applies to the entire read call.
  """

  @callback open(target :: term(), opts :: keyword()) :: {:ok, term()} | {:error, term()}
  @callback write(handle :: term(), binary()) :: :ok | {:error, term()}
  @callback read(handle :: term(), timeout()) :: {:ok, binary()} | {:error, term()}
  @callback close(handle :: term()) :: :ok
  @callback flush(handle :: term()) :: :ok | {:error, term()}

  @optional_callbacks flush: 1
end
