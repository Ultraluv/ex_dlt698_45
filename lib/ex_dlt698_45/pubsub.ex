defmodule ExDlt69845.PubSub do
  @moduledoc """
  DL/T 698.45—2026 F3 Publish/Subscribe topic matching and frame helpers (§6.3.4).

  Implements §6.3.4.3.3 topic filter wildcards:
  * `#` — multi-level wildcard matching parent and any number of child levels
  * `+` — single-level wildcard matching any single topic level
  * `$` — single-character wildcard (not permitted at the start of a filter)
  """
  import Bitwise
  alias ExDlt69845.Codec.JSON
  alias ExDlt69845.Frame
  alias ExDlt69845.Frame.Management

  @doc """
  Returns `true` if `topic` matches `filter` under DL/T 698.45—2026 §6.3.4.3.3 rules.
  """
  @spec topic_matches?(String.t(), String.t()) :: boolean()
  def topic_matches?(filter, topic) when is_binary(filter) and is_binary(topic) do
    if valid_filter?(filter) and valid_publish_topic?(topic) do
      match_levels(:binary.split(filter, "/", [:global]), :binary.split(topic, "/", [:global]))
    else
      false
    end
  end

  @doc """
  Builds a DL/T 698.45—2026 F3 publish `%Frame{}`.

  Options:
  * `:encoding` — `:axdr` (default, binary payload) or `:json` (auto-encodes Elixir terms)
  * `:qos` — `0 | 1 | 2` (default `0`)
  * `:sequence` — `0..255` (default `0`)
  * `:address` — optional `%ExDlt69845.Frame.Address{}`
  * `:service_type` — `:notify` (`3`, default for QoS 0) or `:request` (`0`, required for QoS 1/2)
  """
  @spec publish_frame(String.t(), term(), keyword()) :: {:ok, Frame.t()} | {:error, atom()}
  def publish_frame(topic, payload, opts \\ []) when is_binary(topic) and is_list(opts) do
    encoding = Keyword.get(opts, :encoding, :axdr)
    qos = Keyword.get(opts, :qos, 0)
    default_svc = if qos == 0, do: :notify, else: :request
    svc = if Keyword.get(opts, :service_type, default_svc) == :notify, do: 3, else: 0

    with true <- valid_publish_topic?(topic),
         true <- qos in 0..2,
         {:ok, enc_bits, wire_payload} <- encode_pubsub_payload(encoding, payload) do
      {:ok,
       %Frame{
         version: 2026,
         control: enc_bits ||| 0x04 ||| svc,
         management: %Management{qos: qos, sequence: Keyword.get(opts, :sequence, 0)},
         address: Keyword.get(opts, :address),
         pubsub: {:publish, topic},
         payload: wire_payload
       }}
    else
      false -> {:error, :invalid_pubsub}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Builds a DL/T 698.45—2026 F3 subscribe `%Frame{}`.

  Options:
  * `:qos` — `0 | 1 | 2` (default `0`)
  * `:sequence` — `0..255` (default `0`)
  * `:address` — optional `%ExDlt69845.Frame.Address{}`
  * `:payload` — optional binary payload (default `<<>>`)
  """
  @spec subscribe_frame(String.t(), keyword()) :: {:ok, Frame.t()} | {:error, atom()}
  def subscribe_frame(filter, opts \\ []) when is_binary(filter) and is_list(opts) do
    qos = Keyword.get(opts, :qos, 0)
    payload = Keyword.get(opts, :payload, <<>>)

    if valid_filter?(filter) and qos in 0..2 and is_binary(payload) do
      {:ok,
       %Frame{
         version: 2026,
         control: 0x04,
         management: %Management{qos: qos, sequence: Keyword.get(opts, :sequence, 0)},
         address: Keyword.get(opts, :address),
         pubsub: {:subscribe, filter},
         payload: payload
       }}
    else
      {:error, :invalid_pubsub}
    end
  end

  defp encode_pubsub_payload(:axdr, payload) when is_binary(payload), do: {:ok, 0x00, payload}

  defp encode_pubsub_payload(:json, term) do
    with {:ok, json} <- JSON.encode(term), do: {:ok, 0x40, json}
  end

  defp encode_pubsub_payload(_, _), do: {:error, :invalid_pubsub}

  defp valid_publish_topic?(topic) do
    String.valid?(topic) and :binary.match(topic, [<<0>>, "#", "+", "$"]) == :nomatch
  end

  defp valid_filter?(filter) do
    String.valid?(filter) and :binary.match(filter, <<0>>) == :nomatch and
      not String.starts_with?(filter, "$") and
      Enum.all?(:binary.split(filter, "/", [:global]), fn level ->
        level in ["#", "+"] or :binary.match(level, ["#", "+"]) == :nomatch
      end)
  end

  defp match_levels(["#"], _topic_levels), do: true
  defp match_levels([], []), do: true
  defp match_levels(["+" | f_rest], [_ | t_rest]), do: match_levels(f_rest, t_rest)

  defp match_levels([f | f_rest], [t | t_rest]) do
    level_matches?(f, t) and match_levels(f_rest, t_rest)
  end

  defp match_levels(_, _), do: false

  defp level_matches?(<<>>, <<>>), do: true

  defp level_matches?(<<"$", f_rest::binary>>, <<_::utf8, t_rest::binary>>),
    do: level_matches?(f_rest, t_rest)

  defp level_matches?(<<c::utf8, f_rest::binary>>, <<c::utf8, t_rest::binary>>),
    do: level_matches?(f_rest, t_rest)

  defp level_matches?(_, _), do: false
end
