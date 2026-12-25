defmodule ExDlt69845.Codec.JSON do
  @moduledoc """
  Zero-dependency pure-Elixir RFC 8259 JSON codec and DL/T 698.45—2026 JSON
  frame helper (§6.1.3.2 Table 1, encoding type `2`, control bits 7..5 = `0b010`).

  Works across all supported Erlang/OTP versions without external dependencies.
  """
  import Bitwise
  alias ExDlt69845.{Codec, Frame}
  alias ExDlt69845.Frame.Management

  @json_encoding_bits 0x40

  @doc "Encodes an Elixir term (map, list, string, number, boolean, or `nil`) to UTF-8 JSON."
  @spec encode(term()) :: {:ok, binary()} | {:error, :invalid_json}
  def encode(term) do
    with {:ok, iodata} <- encode_value(term) do
      {:ok, IO.iodata_to_binary(iodata)}
    end
  end

  @doc "Decodes a UTF-8 JSON binary into Elixir terms."
  @spec decode(binary()) :: {:ok, term()} | {:error, :invalid_json}
  def decode(binary) when is_binary(binary) do
    with {:ok, value, rest} <- decode_value(skip_ws(binary)),
         <<>> <- skip_ws(rest) do
      {:ok, value}
    else
      _ -> {:error, :invalid_json}
    end
  end

  @doc """
  Builds and encodes a DL/T 698.45—2026 JSON frame (`encoding_type = 2`).

  Options:
  * `:address` — optional `%ExDlt69845.Frame.Address{}`
  * `:pubsub` — optional `{:publish, topic}` or `{:subscribe, filter}`
  * `:qos` — `0 | 1 | 2` (default `0`)
  * `:sequence` — `0..255` (default `0`)
  * `:service_type` — `:request` (`0`, default) or `:notify` (`3`)
  * `:scramble?` — apply `±0x33` scrambling (default `false`)
  """
  @spec encode_frame(term(), keyword()) :: {:ok, binary()} | {:error, atom()}
  def encode_frame(term, opts \\ []) when is_list(opts) do
    with {:ok, frame} <- build_frame(term, opts) do
      Codec.encode(frame)
    end
  end

  @doc "Builds a DL/T 698.45—2026 JSON `%Frame{}` struct without wire encoding."
  @spec build_frame(term(), keyword()) :: {:ok, Frame.t()} | {:error, atom()}
  def build_frame(term, opts \\ []) when is_list(opts) do
    svc = if Keyword.get(opts, :service_type, :request) == :notify, do: 3, else: 0
    sc = if Keyword.get(opts, :scramble?, false), do: 0x08, else: 0
    qos = Keyword.get(opts, :qos, 0)
    seq = Keyword.get(opts, :sequence, 0)

    with {:ok, payload} <- encode(term) do
      {:ok,
       %Frame{
         version: 2026,
         control: @json_encoding_bits ||| sc ||| 0x04 ||| svc,
         management: %Management{qos: qos, sequence: seq},
         address: Keyword.get(opts, :address),
         pubsub: Keyword.get(opts, :pubsub),
         payload: payload
       }}
    end
  end

  @doc "Decodes a DL/T 698.45—2026 JSON wire frame and parses its JSON payload."
  @spec decode_frame(binary()) :: {:ok, Frame.t(), term()} | {:error, atom()}
  def decode_frame(binary) when is_binary(binary) do
    with {:ok, %Frame{version: 2026, control: control, payload: payload} = frame} <-
           Codec.decode(binary),
         true <- control >>> 5 == 2,
         {:ok, parsed} <- decode(payload) do
      {:ok, frame, parsed}
    else
      false -> {:error, :not_json_frame}
      {:ok, _non_2026} -> {:error, :not_json_frame}
      {:error, reason} -> {:error, reason}
    end
  end

  defp encode_value(nil), do: {:ok, "null"}
  defp encode_value(true), do: {:ok, "true"}
  defp encode_value(false), do: {:ok, "false"}
  defp encode_value(n) when is_integer(n), do: {:ok, Integer.to_string(n)}
  defp encode_value(n) when is_float(n), do: {:ok, Float.to_string(n)}

  defp encode_value(str) when is_binary(str) do
    if String.valid?(str), do: {:ok, [?", escape_string(str), ?"]}, else: {:error, :invalid_json}
  end

  defp encode_value(list) when is_list(list), do: encode_array(list, [])

  defp encode_value(map) when is_map(map) and not is_struct(map) do
    encode_object(Map.to_list(map), [])
  end

  defp encode_value(_), do: {:error, :invalid_json}

  defp encode_array([], acc), do: {:ok, [?[, Enum.intersperse(Enum.reverse(acc), ?,), ?]]}

  defp encode_array([item | rest], acc) do
    with {:ok, encoded} <- encode_value(item) do
      encode_array(rest, [encoded | acc])
    end
  end

  defp encode_object([], acc), do: {:ok, [?{, Enum.intersperse(Enum.reverse(acc), ?,), ?}]}

  defp encode_object([{key, val} | rest], acc) do
    with {:ok, k} <- encode_key(key),
         {:ok, v} <- encode_value(val) do
      encode_object(rest, [[k, ?:, v] | acc])
    end
  end

  defp encode_key(key) when is_binary(key), do: encode_value(key)
  defp encode_key(key) when is_atom(key), do: encode_value(Atom.to_string(key))
  defp encode_key(_), do: {:error, :invalid_json}

  defp escape_string(str), do: escape_bytes(str, [])

  defp escape_bytes(<<>>, acc), do: Enum.reverse(acc)
  defp escape_bytes(<<?", rest::binary>>, acc), do: escape_bytes(rest, [~S(\") | acc])
  defp escape_bytes(<<?\\, rest::binary>>, acc), do: escape_bytes(rest, [~S(\\) | acc])
  defp escape_bytes(<<?\n, rest::binary>>, acc), do: escape_bytes(rest, [~S(\n) | acc])
  defp escape_bytes(<<?\r, rest::binary>>, acc), do: escape_bytes(rest, [~S(\r) | acc])
  defp escape_bytes(<<?\t, rest::binary>>, acc), do: escape_bytes(rest, [~S(\t) | acc])
  defp escape_bytes(<<?\b, rest::binary>>, acc), do: escape_bytes(rest, [~S(\b) | acc])
  defp escape_bytes(<<?\f, rest::binary>>, acc), do: escape_bytes(rest, [~S(\f) | acc])

  defp escape_bytes(<<c, rest::binary>>, acc) when c < 0x20 do
    hex = c |> Integer.to_string(16) |> String.pad_leading(4, "0")
    escape_bytes(rest, ["\\u" <> hex | acc])
  end

  defp escape_bytes(<<c::utf8, rest::binary>>, acc), do: escape_bytes(rest, [<<c::utf8>> | acc])

  defp skip_ws(<<c, rest::binary>>) when c in [?\s, ?\t, ?\n, ?\r], do: skip_ws(rest)
  defp skip_ws(bin), do: bin

  defp decode_value(<<"null", rest::binary>>), do: {:ok, nil, rest}
  defp decode_value(<<"true", rest::binary>>), do: {:ok, true, rest}
  defp decode_value(<<"false", rest::binary>>), do: {:ok, false, rest}
  defp decode_value(<<?", rest::binary>>), do: decode_string(rest, [])
  defp decode_value(<<?[, rest::binary>>), do: decode_array_start(skip_ws(rest))
  defp decode_value(<<?{, rest::binary>>), do: decode_object_start(skip_ws(rest))

  defp decode_value(<<c, _::binary>> = bin) when c == ?- or c in ?0..?9,
    do: decode_number(bin)

  defp decode_value(_), do: {:error, :invalid_json}

  defp decode_string(<<?", rest::binary>>, acc),
    do: {:ok, IO.iodata_to_binary(Enum.reverse(acc)), rest}

  defp decode_string(<<?\\, ?", rest::binary>>, acc), do: decode_string(rest, [?" | acc])
  defp decode_string(<<?\\, ?\\, rest::binary>>, acc), do: decode_string(rest, [?\\ | acc])
  defp decode_string(<<?\\, ?/, rest::binary>>, acc), do: decode_string(rest, [?/ | acc])
  defp decode_string(<<?\\, ?n, rest::binary>>, acc), do: decode_string(rest, [?\n | acc])
  defp decode_string(<<?\\, ?r, rest::binary>>, acc), do: decode_string(rest, [?\r | acc])
  defp decode_string(<<?\\, ?t, rest::binary>>, acc), do: decode_string(rest, [?\t | acc])
  defp decode_string(<<?\\, ?b, rest::binary>>, acc), do: decode_string(rest, [?\b | acc])
  defp decode_string(<<?\\, ?f, rest::binary>>, acc), do: decode_string(rest, [?\f | acc])

  defp decode_string(<<?\\, ?u, hex::binary-size(4), rest::binary>>, acc) do
    case Integer.parse(hex, 16) do
      {cp, ""} when cp not in 0xD800..0xDFFF -> decode_string(rest, [<<cp::utf8>> | acc])
      _ -> {:error, :invalid_json}
    end
  end

  defp decode_string(<<c::utf8, rest::binary>>, acc) when c >= 0x20 and c != ?\\,
    do: decode_string(rest, [<<c::utf8>> | acc])

  defp decode_string(_, _), do: {:error, :invalid_json}

  defp decode_array_start(<<?], rest::binary>>), do: {:ok, [], rest}
  defp decode_array_start(bin), do: decode_array_items(bin, [])

  defp decode_array_items(bin, acc) do
    with {:ok, val, rest} <- decode_value(skip_ws(bin)) do
      case skip_ws(rest) do
        <<?,, more::binary>> -> decode_array_items(more, [val | acc])
        <<?], more::binary>> -> {:ok, Enum.reverse([val | acc]), more}
        _ -> {:error, :invalid_json}
      end
    end
  end

  defp decode_object_start(<<?}, rest::binary>>), do: {:ok, %{}, rest}
  defp decode_object_start(bin), do: decode_object_pairs(bin, %{})

  defp decode_object_pairs(bin, acc) do
    with <<?", after_q::binary>> <- skip_ws(bin),
         {:ok, key, rest} <- decode_string(after_q, []),
         <<?:, after_colon::binary>> <- skip_ws(rest),
         {:ok, val, rest} <- decode_value(skip_ws(after_colon)) do
      decode_object_next(skip_ws(rest), Map.put(acc, key, val))
    else
      _ -> {:error, :invalid_json}
    end
  end

  defp decode_object_next(<<?,, more::binary>>, acc), do: decode_object_pairs(more, acc)
  defp decode_object_next(<<?}, more::binary>>, acc), do: {:ok, acc, more}
  defp decode_object_next(_, _), do: {:error, :invalid_json}

  defp decode_number(bin) do
    case Regex.run(~r/^-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/, bin) do
      [token] ->
        rest = binary_part(bin, byte_size(token), byte_size(bin) - byte_size(token))
        parse_number_token(token, rest)

      nil ->
        {:error, :invalid_json}
    end
  end

  defp parse_number_token(token, rest) do
    if String.contains?(token, [".", "e", "E"]) do
      float_str = if String.contains?(token, "."), do: token, else: ensure_decimal(token)

      case Float.parse(float_str) do
        {num, ""} -> {:ok, num, rest}
        _ -> {:error, :invalid_json}
      end
    else
      {num, ""} = Integer.parse(token)
      {:ok, num, rest}
    end
  end

  defp ensure_decimal(token) do
    String.replace(token, ~r/[eE]/, ".0e", global: false)
  end
end
