defmodule ExDlt69845.SecurityProvider do
  @moduledoc """
  Behaviour for pluggable ESAM / cryptographic backends used with
  `ExDlt69845.APDU.Security`.
  """

  alias ExDlt69845.APDU.Security

  @callback protect(apdu :: binary(), opts :: keyword()) ::
              {:ok, Security.request()} | {:error, term()}
  @callback unprotect(response :: Security.response(), opts :: keyword()) ::
              {:ok, binary()} | {:error, term()}
end
