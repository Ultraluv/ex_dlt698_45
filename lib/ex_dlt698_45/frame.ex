defmodule ExDlt69845.Frame do
  @moduledoc """
  A link frame with the application payload as a binary.

  `control` is the complete control byte. Its version and fragmentation
  flags must agree with the rest of the frame. `payload` holds the logical
  bytes before scrambling on encode and after descrambling on decode.

  2017 frames require `address`. 2026 frames require `management` and can
  carry any subset of the address, fragmentation and publish/subscribe options.
  """

  alias __MODULE__.{Address, Fragment, Management}

  @enforce_keys [:version, :control]
  defstruct [
    :version,
    :control,
    :address,
    :management,
    :fragment,
    :pubsub,
    length_unit: :bytes,
    payload: <<>>
  ]

  @type version :: 2017 | 2026
  @type t :: %__MODULE__{
          version: version(),
          control: byte(),
          address: Address.t() | nil,
          management: Management.t() | nil,
          fragment: Fragment.t() | nil,
          pubsub: {:publish | :subscribe, String.t()} | nil,
          length_unit: :bytes | :kilobytes,
          payload: binary()
        }

  defmodule Address do
    @moduledoc """
    The address domain, with server bytes in wire order and an integer client address.

    For 2017, `logical` is the two-bit logical address. For 2026 it is the
    trailing logical device byte, separate from the physical `server` bytes.
    The 2026 broadcast form uses `server: <<0xAA>>` and `logical: nil`.
    """
    @enforce_keys [:server]
    defstruct [:server, type: :single, logical: 0, client: 0]

    @type t :: %__MODULE__{
            type: :single | :wildcard | :group | :broadcast,
            logical: byte() | nil,
            server: binary(),
            client: byte()
          }

    @doc """
    Builds an `%Address{}` from a human-readable hex/BCD meter address string
    (MSB first, e.g. `"123456789012"`), converting it into wire-order bytes
    (LSB byte first).
    """
    @spec from_string(String.t(), keyword()) :: {:ok, t()} | {:error, :invalid_address}
    def from_string(hex, opts \\ []) when is_binary(hex) and is_list(opts) do
      clean = hex |> String.replace(~r/\s+/, "") |> String.upcase()

      with true <- clean != "" and rem(byte_size(clean), 2) == 0,
           {:ok, msb_bytes} <- Base.decode16(clean),
           wire_bytes = reverse_bytes(msb_bytes),
           type = Keyword.get(opts, :type, infer_type(clean)),
           logical = Keyword.get(opts, :logical, if(type == :broadcast, do: nil, else: 0)),
           client = Keyword.get(opts, :client, 0),
           true <- type in [:single, :wildcard, :group, :broadcast] and client in 0..255 do
        {:ok, %__MODULE__{type: type, server: wire_bytes, logical: logical, client: client}}
      else
        _ -> {:error, :invalid_address}
      end
    end

    @doc """
    Formats an `%Address{}` server wire bytes as an uppercase human-readable
    MSB-first hex string.
    """
    @spec to_string(t()) :: String.t()
    def to_string(%__MODULE__{server: server}) when is_binary(server) do
      server |> reverse_bytes() |> Base.encode16()
    end

    defp reverse_bytes(binary) do
      binary |> :binary.bin_to_list() |> Enum.reverse() |> :binary.list_to_bin()
    end

    defp infer_type("AA"), do: :broadcast

    defp infer_type(hex) do
      if String.contains?(hex, "A"), do: :wildcard, else: :single
    end
  end

  defmodule Fragment do
    @moduledoc "The two-byte fragmentation domain for a single fragment."
    @enforce_keys [:type, :sequence]
    defstruct [:type, :sequence]

    @type t :: %__MODULE__{
            type: :first | :last | :ack | :middle,
            sequence: 0..4095
          }
  end

  defmodule Management do
    @moduledoc """
    The 2026 management domain. The frame options determine which flags are set.
    `option_flag_bytes` preserves the width of the option bitmap, including
    reserved octets transmitted as zero.
    """
    defstruct qos: 0, priority: 0, sequence: 0, option_flag_bytes: 1

    @type t :: %__MODULE__{
            qos: 0..2,
            priority: 0..1,
            sequence: byte(),
            option_flag_bytes: 1..16
          }
  end
end
