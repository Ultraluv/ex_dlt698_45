defmodule ExDlt69845.Client do
  @moduledoc """
  Single-owner DL/T 698.45 client for 2017 and 2026 application exchanges.
  Each call returns the updated client for the next call.

  Supports single and wildcard addresses, LINK management, CONNECT/RELEASE
  association management, GET/SET/ACTION (normal, list, record, next, auto-next,
  MD5, ThenGet), full PROXY (sub-services `0x01`–`0x08`), 2026 COMPACT-GET/SET,
  2026 JSON encoding, 2026 F3 Publish/Subscribe, optional `TimeTag`, optional
  transparent `SecurityProvider` protection (`0x10`/`0x90`), link-layer
  fragmentation/reassembly with configurable retries (`Link.Fragmenter`),
  2026 QoS 1/2 confirmation (`Link.QoS`), and serial-friendly flush & timeout
  resilience.
  """
  import Bitwise

  alias ExDlt69845.APDU
  alias ExDlt69845.APDU.{Action, Compact, Connect, Get, Link, Proxy, Release, Security, Set}
  alias ExDlt69845.Codec.{Fields, JSON}
  alias ExDlt69845.{Connection, Frame, ObjectId, PubSub, Telemetry}
  alias ExDlt69845.Frame.{Address, Fragment, Management}
  alias ExDlt69845.Link.{Fragmenter, QoS}
  alias ExDlt69845.Transport.{Serial, TCP, Virtual}

  @enforce_keys [:connection, :address, :fragmenter, :qos_state]
  defstruct [
    :connection,
    :address,
    :fragmenter,
    :qos_state,
    :last_response,
    :security_provider,
    :max_fragment_payload,
    :fragment_ack_timeout_ms,
    :qos_ack_timeout_ms,
    :time_tag,
    version: 2017,
    qos: 0,
    piid: 1,
    sequence: 0,
    close_on_timeout: true,
    flush_before_request: false,
    security_options: [],
    fragment_retries: 0,
    qos_retries: 0,
    telemetry_context: %{}
  ]

  @opaque t :: %__MODULE__{
            connection: Connection.t(),
            address: Address.t(),
            version: Frame.version(),
            qos: 0..2,
            piid: 0..63,
            sequence: byte(),
            last_response: map() | nil,
            close_on_timeout: boolean(),
            flush_before_request: boolean(),
            security_provider: module() | nil,
            security_options: keyword(),
            max_fragment_payload: pos_integer() | nil,
            fragment_retries: non_neg_integer(),
            fragment_ack_timeout_ms: pos_integer() | nil,
            qos_retries: non_neg_integer(),
            qos_ack_timeout_ms: pos_integer() | nil,
            time_tag: APDU.time_tag(),
            fragmenter: Fragmenter.t(),
            qos_state: QoS.t(),
            telemetry_context: map()
          }

  @type publication :: %{
          topic: String.t(),
          payload: term(),
          encoding: :axdr | :json
        }

  @doc """
  Opens a connection for single or wildcard address requests.

  Options:
  * `:version` — `2017` (default) or `2026`
  * `:qos` — 2026 link-layer QoS level `0` (default), `1`, or `2` (must be `0` for 2017)
  * `:qos_retries` — retries when awaiting a 2026 QoS 1/2 ACK (default `0`)
  * `:qos_ack_timeout_ms` — optional per-attempt ACK wait cap in ms for QoS retries
  * `:close_on_timeout` — closes the connection on request timeout (default `false`
    for `Transport.Serial` / `Transport.Virtual`, `true` otherwise)
  * `:flush_before_request` — flushes stale receive bytes and partial frames before
    sending each request (default `true` for `Transport.Serial` / `Transport.Virtual`,
    `false` otherwise)
  * `:security_provider` — optional module implementing `ExDlt69845.SecurityProvider`
  * `:security_options` — keyword list passed to the security provider
  * `:max_fragment_payload` — optional maximum payload bytes per link fragment
  * `:fragment_retries` — per-fragment ACK timeout retries when sending fragments (default `0`)
  * `:fragment_ack_timeout_ms` — optional per-attempt fragment ACK timeout cap in ms
  * `:time_tag` — optional `TimeTag` attached to outgoing APDU requests (default `nil`)
  * `:telemetry_context` — optional map/keyword list merged into telemetry metadata
  """
  @spec open(term(), Address.t(), keyword()) :: {:ok, t()} | {:error, term()}
  def open(target, address, opts \\ [])

  def open(target, %Address{type: type} = address, opts) when type in [:single, :wildcard] do
    version = Keyword.get(opts, :version, 2017)
    transport = Keyword.get(opts, :transport, TCP)
    serial_like? = transport in [Serial, Virtual]
    parsed = extract_open_options(opts, serial_like?)

    with :ok <- validate_version(version),
         :ok <- validate_client_options(version, parsed),
         {:ok, _encoded} <- Fields.encode_address(address, version),
         {:ok, connection} <- Connection.open(target, opts) do
      {:ok, build_client(connection, address, version, parsed)}
    end
  end

  def open(_, _, _), do: {:error, :invalid_address}

  defp extract_open_options(opts, serial_like?) do
    %{
      qos: Keyword.get(opts, :qos, 0),
      qos_retries: Keyword.get(opts, :qos_retries, 0),
      qos_ack_timeout_ms: Keyword.get(opts, :qos_ack_timeout_ms),
      close_on_timeout: Keyword.get(opts, :close_on_timeout, not serial_like?),
      flush_before_request: Keyword.get(opts, :flush_before_request, serial_like?),
      security_provider: Keyword.get(opts, :security_provider),
      security_options: Keyword.get(opts, :security_options, []),
      max_fragment_payload: Keyword.get(opts, :max_fragment_payload),
      fragment_retries: Keyword.get(opts, :fragment_retries, 0),
      fragment_ack_timeout_ms: Keyword.get(opts, :fragment_ack_timeout_ms),
      time_tag: Keyword.get(opts, :time_tag),
      telemetry_context: Telemetry.normalize_context(Keyword.get(opts, :telemetry_context))
    }
  end

  defp build_client(connection, address, version, parsed) do
    %__MODULE__{
      connection: connection,
      address: address,
      version: version,
      qos: parsed.qos,
      qos_retries: parsed.qos_retries,
      qos_ack_timeout_ms: parsed.qos_ack_timeout_ms,
      close_on_timeout: parsed.close_on_timeout,
      flush_before_request: parsed.flush_before_request,
      security_provider: parsed.security_provider,
      security_options: parsed.security_options,
      max_fragment_payload: parsed.max_fragment_payload,
      fragment_retries: parsed.fragment_retries,
      fragment_ack_timeout_ms: parsed.fragment_ack_timeout_ms,
      time_tag: parsed.time_tag,
      fragmenter: Fragmenter.new(),
      qos_state: QoS.new(),
      telemetry_context: parsed.telemetry_context
    }
  end

  defp validate_version(version) when version in [2017, 2026], do: :ok
  defp validate_version(_), do: {:error, :unsupported_version}

  defp validate_client_options(version, opts) do
    if valid_qos_opt?(version, opts) and valid_fragment_opt?(opts) and valid_provider_opt?(opts) do
      case APDU.encode_time_tag(opts.time_tag) do
        {:ok, _} -> :ok
        {:error, _} -> {:error, :invalid_option}
      end
    else
      {:error, :invalid_option}
    end
  end

  defp valid_qos_opt?(2017, %{qos: 0} = opts),
    do: non_neg_int?(opts.qos_retries) and opt_pos_int?(opts.qos_ack_timeout_ms)

  defp valid_qos_opt?(2026, %{qos: qos} = opts) when qos in 0..2,
    do: non_neg_int?(opts.qos_retries) and opt_pos_int?(opts.qos_ack_timeout_ms)

  defp valid_qos_opt?(_, _), do: false

  defp valid_fragment_opt?(opts) do
    opt_pos_int?(opts.max_fragment_payload) and non_neg_int?(opts.fragment_retries) and
      opt_pos_int?(opts.fragment_ack_timeout_ms)
  end

  defp valid_provider_opt?(%{security_provider: provider}) do
    is_nil(provider) or (is_atom(provider) and not is_boolean(provider))
  end

  defp non_neg_int?(v), do: is_integer(v) and v >= 0
  defp opt_pos_int?(nil), do: true
  defp opt_pos_int?(v), do: is_integer(v) and v > 0

  @doc "Sets or clears the optional `TimeTag` attached to outgoing APDU requests."
  @spec set_time_tag(t(), APDU.time_tag()) :: {:ok, t()} | {:error, :invalid_time_tag}
  def set_time_tag(%__MODULE__{} = client, time_tag) do
    with {:ok, _} <- APDU.encode_time_tag(time_tag) do
      {:ok, %{client | time_tag: time_tag}}
    end
  end

  @doc "Reads a four-byte OAD with one overall response timeout in milliseconds."
  @spec get(t(), binary(), pos_integer()) ::
          {:ok, {:data, term()} | {:dar, byte()}, t()} | {:error, term(), t()}
  def get(%__MODULE__{} = client, oad, timeout \\ 5_000) do
    payload = wrap_encode(Get.encode_request(client.piid, oad, client.time_tag))
    exchange(client, :get, :app, payload, &Get.response(&1, client.piid, oad), timeout)
  end

  @doc """
  Reads a numeric OAD and converts it using `ObjectId` metadata (or explicit `:scaler`)
  plus optional transformer ratios (`:ct`, `:pt`, `:multiplier`).
  """
  @spec get_scaled(t(), binary() | non_neg_integer() | String.t(), keyword(), pos_integer()) ::
          {:ok, {:scaled, float(), ObjectId.Info.t() | nil} | {:dar, byte()}, t()}
          | {:error, term(), t()}
  def get_scaled(%__MODULE__{} = client, oad_input, opts \\ [], timeout \\ 5_000) do
    case ObjectId.normalize_oad(oad_input) do
      {:ok, oad} -> client |> get(oad, timeout) |> scale_get_result(oad, opts)
      {:error, _} -> {:error, :invalid_request, client}
    end
  end

  defp scale_get_result({:ok, {:data, value}, next_client}, oad, opts) do
    info = lookup_object_info(oad)
    scaler = Keyword.get(opts, :scaler, if(info, do: info.scaler, else: 0))

    case extract_number(value) do
      {:ok, num} -> {:ok, {:scaled, ObjectId.scale(num, scaler, opts), info}, next_client}
      :error -> {:error, :non_numeric_data, next_client}
    end
  end

  defp scale_get_result(other, _oad, _opts), do: other

  defp lookup_object_info(oad) do
    case ObjectId.lookup(oad) do
      {:ok, entry} -> entry
      {:error, _} -> nil
    end
  end

  @doc "Reads a list of four-byte OADs and returns each OAD with its data or DAR."
  @spec get_list(t(), [binary()], pos_integer()) ::
          {:ok, {:list, [{binary(), {:data, term()} | {:dar, byte()}}]}, t()}
          | {:error, term(), t()}
  def get_list(%__MODULE__{} = client, oads, timeout \\ 5_000) do
    payload = wrap_encode(Get.encode_list_request(client.piid, oads, client.time_tag))
    exchange(client, :get_list, :app, payload, &Get.response(&1, client.piid, oads), timeout)
  end

  @doc "Reads a record object using an RSD row selector and RCSD column list."
  @spec get_record(t(), binary(), term(), list(), pos_integer()) ::
          {:ok, {:record, APDU.record_result()}, t()} | {:error, term(), t()}
  def get_record(%__MODULE__{} = client, oad, rsd, rcsd, timeout \\ 5_000) do
    payload =
      wrap_encode(Get.encode_record_request(client.piid, oad, rsd, rcsd, client.time_tag))

    exchange(
      client,
      :get_record,
      :app,
      payload,
      &Get.record_response(&1, client.piid, oad),
      timeout
    )
  end

  @doc "Reads a list of `{oad, rsd, rcsd}` record specifications."
  @spec get_record_list(t(), [Get.record_spec()], pos_integer()) ::
          {:ok, {:record_list, [APDU.record_result()]}, t()} | {:error, term(), t()}
  def get_record_list(%__MODULE__{} = client, specs, timeout \\ 5_000) do
    payload = wrap_encode(Get.encode_record_list_request(client.piid, specs, client.time_tag))
    oads = extract_ok(payload, fn -> Enum.map(specs, fn {oad, _, _} -> oad end) end)

    exchange(
      client,
      :get_record_list,
      :app,
      payload,
      &Get.record_list_response(&1, client.piid, oads),
      timeout
    )
  end

  @doc "Reads the next block of a segmented GET response."
  @spec get_next(t(), 0..65_535, pos_integer()) ::
          {:ok, {:next, Get.next_response()}, t()} | {:error, term(), t()}
  def get_next(%__MODULE__{} = client, block_number, timeout \\ 5_000) do
    payload = wrap_encode(Get.encode_next_request(client.piid, block_number, client.time_tag))
    exchange(client, :get_next, :app, payload, &Get.next_response(&1, client.piid), timeout)
  end

  @doc """
  Automatically loops `GetRequestNext` (`0x05 0x05`) until `last?: true` and merges
  all `{:normals, items}` or `{:records, records}` blocks into one result.

  Options:
  * `:start_block` — initial block number (default `1`)
  * `:max_blocks` — upper bound on fetched blocks to prevent infinite loops (default `256`)
  """
  @spec get_all_next(t(), keyword(), pos_integer()) ::
          {:ok,
           {:normals, [APDU.normal_item()]} | {:records, [APDU.record_result()]} | {:dar, byte()},
           t()}
          | {:error, term(), t()}
  def get_all_next(%__MODULE__{} = client, opts \\ [], timeout \\ 5_000) when is_list(opts) do
    start_block = Keyword.get(opts, :start_block, 1)
    max_blocks = Keyword.get(opts, :max_blocks, 256)

    if start_block in 0..65_535 and is_integer(max_blocks) and max_blocks > 0 do
      collect_next_blocks(client, start_block, max_blocks, nil, [], timeout)
    else
      {:error, :invalid_request, client}
    end
  end

  defp collect_next_blocks(client, block, remaining, kind, acc, timeout) do
    case get_next(client, block, timeout) do
      {:ok, {:next, %{result: {:dar, code}}}, next_client} ->
        {:ok, {:dar, code}, next_client}

      {:ok, {:next, next_resp}, next_client} ->
        merge_next_block(next_client, next_resp, remaining, kind, acc, timeout)

      {:error, reason, next_client} ->
        {:error, reason, next_client}
    end
  end

  defp merge_next_block(client, %{result: {blk_kind, _}}, _rem, kind, _acc, _timeout)
       when not is_nil(kind) and kind != blk_kind do
    {:error, :inconsistent_next_blocks, client}
  end

  defp merge_next_block(client, %{last?: true, result: {blk_kind, items}}, _rem, _kind, acc, _) do
    {:ok, {blk_kind, acc ++ items}, client}
  end

  defp merge_next_block(client, %{last?: false}, 1, _kind, _acc, _timeout) do
    {:error, :max_blocks_exceeded, client}
  end

  defp merge_next_block(
         client,
         %{last?: false, block: block, result: {blk_kind, items}},
         rem,
         _kind,
         acc,
         timeout
       ) do
    collect_next_blocks(client, block + 1, rem - 1, blk_kind, acc ++ items, timeout)
  end

  @doc "Requests the MD5 digest of a four-byte OAD value."
  @spec get_md5(t(), binary(), pos_integer()) ::
          {:ok, {:md5, binary()} | {:dar, byte()}, t()} | {:error, term(), t()}
  def get_md5(%__MODULE__{} = client, oad, timeout \\ 5_000) do
    payload = wrap_encode(Get.encode_md5_request(client.piid, oad, client.time_tag))
    exchange(client, :get_md5, :app, payload, &Get.md5_response(&1, client.piid, oad), timeout)
  end

  @doc "Writes one A-XDR value to a four-byte OAD and returns the meter's DAR."
  @spec set(t(), binary(), term(), pos_integer()) ::
          {:ok, {:dar, byte()}, t()} | {:error, term(), t()}
  def set(%__MODULE__{} = client, oad, value, timeout \\ 5_000) do
    payload = wrap_encode(Set.encode_request(client.piid, oad, value, client.time_tag))
    exchange(client, :set, :app, payload, &Set.response(&1, client.piid, oad), timeout)
  end

  @doc "Writes a list of `{oad, value}` pairs and returns each OAD with its DAR."
  @spec set_list(t(), [{binary(), term()}], pos_integer()) ::
          {:ok, {:list, [{binary(), {:dar, byte()}}]}, t()} | {:error, term(), t()}
  def set_list(%__MODULE__{} = client, items, timeout \\ 5_000) do
    payload = wrap_encode(Set.encode_list_request(client.piid, items, client.time_tag))
    oads = extract_ok(payload, fn -> Enum.map(items, fn {oad, _} -> oad end) end)
    exchange(client, :set_list, :app, payload, &Set.response(&1, client.piid, oads), timeout)
  end

  @doc "Executes SET-ThenGetNormalList for `[{set_oad, value, read_oad, delay_s}]`."
  @spec set_then_get(t(), [{<<_::32>>, term(), <<_::32>>, byte()}], pos_integer()) ::
          {:ok, {:then_get_list, list()}, t()} | {:error, term(), t()}
  def set_then_get(%__MODULE__{} = client, items, timeout \\ 5_000) do
    payload = wrap_encode(Set.encode_then_get_request(client.piid, items, client.time_tag))

    pairs =
      extract_ok(payload, fn ->
        Enum.map(items, fn {set_oad, _, read_oad, _} -> {set_oad, read_oad} end)
      end)

    exchange(
      client,
      :set_then_get,
      :app,
      payload,
      &Set.then_get_response(&1, client.piid, pairs),
      timeout
    )
  end

  @doc "Invokes one four-byte OMD with an A-XDR parameter and returns its DAR and optional data."
  @spec action(t(), binary(), term(), pos_integer()) ::
          {:ok, Action.action_result(), t()} | {:error, term(), t()}
  def action(%__MODULE__{} = client, omd, param, timeout \\ 5_000) do
    payload = wrap_encode(Action.encode_request(client.piid, omd, param, client.time_tag))
    exchange(client, :action, :app, payload, &Action.response(&1, client.piid, omd), timeout)
  end

  @doc "Invokes a list of `{omd, param}` pairs and returns each OMD with its DAR and optional data."
  @spec action_list(t(), [{binary(), term()}], pos_integer()) ::
          {:ok, {:list, [{binary(), Action.action_result()}]}, t()} | {:error, term(), t()}
  def action_list(%__MODULE__{} = client, items, timeout \\ 5_000) do
    payload = wrap_encode(Action.encode_list_request(client.piid, items, client.time_tag))
    omds = extract_ok(payload, fn -> Enum.map(items, fn {omd, _} -> omd end) end)

    exchange(
      client,
      :action_list,
      :app,
      payload,
      &Action.response(&1, client.piid, omds),
      timeout
    )
  end

  @doc "Executes ACTION-ThenGetNormalList for `[{omd, param, read_oad, delay_s}]`."
  @spec action_then_get(t(), [{<<_::32>>, term(), <<_::32>>, byte()}], pos_integer()) ::
          {:ok, {:then_get_list, list()}, t()} | {:error, term(), t()}
  def action_then_get(%__MODULE__{} = client, items, timeout \\ 5_000) do
    payload = wrap_encode(Action.encode_then_get_request(client.piid, items, client.time_tag))

    pairs =
      extract_ok(payload, fn ->
        Enum.map(items, fn {omd, _, read_oad, _} -> {omd, read_oad} end)
      end)

    exchange(
      client,
      :action_then_get,
      :app,
      payload,
      &Action.then_get_response(&1, client.piid, pairs),
      timeout
    )
  end

  @doc "Sends a ProxyGetRequestList (0x09 0x01)."
  @spec proxy_get_list(t(), 0..65_535, [Proxy.proxy_get_target()], pos_integer()) ::
          {:ok, {:proxy_get_list, list()}, t()} | {:error, term(), t()}
  def proxy_get_list(%__MODULE__{} = client, total_timeout, targets, timeout \\ 5_000) do
    payload =
      wrap_encode(
        Proxy.encode_get_list_request(client.piid, total_timeout, targets, client.time_tag)
      )

    exchange(
      client,
      :proxy_get_list,
      :app,
      payload,
      &Proxy.get_list_response(&1, client.piid),
      timeout
    )
  end

  @doc "Sends a ProxyGetRequestRecord (0x09 0x02)."
  @spec proxy_get_record(
          t(),
          0..65_535,
          binary(),
          <<_::32>>,
          term(),
          list(),
          pos_integer()
        ) ::
          {:ok, {:proxy_get_record, {binary(), APDU.record_result()}}, t()}
          | {:error, term(), t()}
  def proxy_get_record(
        %__MODULE__{} = client,
        proxy_timeout,
        tsa,
        oad,
        rsd,
        rcsd,
        timeout \\ 5_000
      ) do
    payload =
      wrap_encode(
        Proxy.encode_get_record_request(
          client.piid,
          proxy_timeout,
          tsa,
          oad,
          rsd,
          rcsd,
          client.time_tag
        )
      )

    exchange(
      client,
      :proxy_get_record,
      :app,
      payload,
      &Proxy.get_record_response(&1, client.piid),
      timeout
    )
  end

  @doc "Sends a ProxySetRequestList (0x09 0x03)."
  @spec proxy_set_list(t(), 0..65_535, [Proxy.proxy_set_target()], pos_integer()) ::
          {:ok, {:proxy_set_list, list()}, t()} | {:error, term(), t()}
  def proxy_set_list(%__MODULE__{} = client, total_timeout, targets, timeout \\ 5_000) do
    payload =
      wrap_encode(
        Proxy.encode_set_list_request(client.piid, total_timeout, targets, client.time_tag)
      )

    exchange(
      client,
      :proxy_set_list,
      :app,
      payload,
      &Proxy.set_list_response(&1, client.piid),
      timeout
    )
  end

  @doc "Sends a ProxySetThenGetRequestList (0x09 0x04)."
  @spec proxy_set_then_get_list(t(), 0..65_535, [Proxy.proxy_then_get_target()], pos_integer()) ::
          {:ok, {:proxy_set_then_get_list, list()}, t()} | {:error, term(), t()}
  def proxy_set_then_get_list(%__MODULE__{} = client, total_timeout, targets, timeout \\ 5_000) do
    payload =
      wrap_encode(
        Proxy.encode_set_then_get_list_request(
          client.piid,
          total_timeout,
          targets,
          client.time_tag
        )
      )

    exchange(
      client,
      :proxy_set_then_get_list,
      :app,
      payload,
      &Proxy.set_then_get_list_response(&1, client.piid),
      timeout
    )
  end

  @doc "Sends a ProxyActionRequestList (0x09 0x05)."
  @spec proxy_action_list(t(), 0..65_535, [Proxy.proxy_set_target()], pos_integer()) ::
          {:ok, {:proxy_action_list, list()}, t()} | {:error, term(), t()}
  def proxy_action_list(%__MODULE__{} = client, total_timeout, targets, timeout \\ 5_000) do
    payload =
      wrap_encode(
        Proxy.encode_action_list_request(client.piid, total_timeout, targets, client.time_tag)
      )

    exchange(
      client,
      :proxy_action_list,
      :app,
      payload,
      &Proxy.action_list_response(&1, client.piid),
      timeout
    )
  end

  @doc "Sends a ProxyActionThenGetRequestList (0x09 0x06)."
  @spec proxy_action_then_get_list(t(), 0..65_535, [Proxy.proxy_then_get_target()], pos_integer()) ::
          {:ok, {:proxy_action_then_get_list, list()}, t()} | {:error, term(), t()}
  def proxy_action_then_get_list(%__MODULE__{} = client, total_timeout, targets, timeout \\ 5_000) do
    payload =
      wrap_encode(
        Proxy.encode_action_then_get_list_request(
          client.piid,
          total_timeout,
          targets,
          client.time_tag
        )
      )

    exchange(
      client,
      :proxy_action_then_get_list,
      :app,
      payload,
      &Proxy.action_then_get_list_response(&1, client.piid),
      timeout
    )
  end

  @doc "Sends a ProxyTransCommandRequest (0x09 0x07)."
  @spec proxy_trans_command(
          t(),
          <<_::32>>,
          Proxy.comdcb(),
          0..65_535,
          0..65_535,
          binary(),
          pos_integer()
        ) :: {:ok, {:trans_data, binary()} | {:dar, byte()}, t()} | {:error, term(), t()}
  def proxy_trans_command(
        %__MODULE__{} = client,
        port_oad,
        comdcb,
        frame_timeout_s,
        byte_timeout_ms,
        command,
        timeout \\ 5_000
      ) do
    payload =
      wrap_encode(
        Proxy.encode_trans_command_request(
          client.piid,
          port_oad,
          comdcb,
          frame_timeout_s,
          byte_timeout_ms,
          command,
          client.time_tag
        )
      )

    exchange(
      client,
      :proxy_trans_command,
      :app,
      payload,
      &Proxy.trans_command_response(&1, client.piid, port_oad),
      timeout
    )
  end

  @doc "Sends a ProxyInnerTransCommandRequest (0x09 0x08, DL/T 698.45—2026)."
  @spec proxy_inner_trans_command(t(), [Proxy.inner_command()], pos_integer()) ::
          {:ok, {:proxy_inner_trans, list()}, t()} | {:error, term(), t()}
  def proxy_inner_trans_command(%__MODULE__{} = client, commands, timeout \\ 5_000) do
    payload =
      wrap_encode(
        Proxy.encode_inner_trans_command_request(client.piid, commands, client.time_tag)
      )

    exchange(
      client,
      :proxy_inner_trans_command,
      :app,
      payload,
      &Proxy.inner_trans_command_response(&1, client.piid),
      timeout
    )
  end

  @doc "Sends a DL/T 698.45—2026 COMPACT-GET Normal (0x45 0x01)."
  @spec compact_get(t(), <<_::32>>, pos_integer()) ::
          {:ok, Compact.get_result(), t()} | {:error, term(), t()}
  def compact_get(%__MODULE__{} = client, oad, timeout \\ 5_000) do
    payload = wrap_encode(Compact.encode_get_request(client.piid, oad, client.time_tag))
    exchange(client, :compact_get, :app, payload, &Compact.get_response(&1, client.piid), timeout)
  end

  @doc "Sends a DL/T 698.45—2026 COMPACT-GET NormalList (0x45 0x02)."
  @spec compact_get_list(t(), [<<_::32>>], pos_integer()) ::
          {:ok, {:compact_list, [Compact.get_result()]}, t()} | {:error, term(), t()}
  def compact_get_list(%__MODULE__{} = client, oads, timeout \\ 5_000) do
    payload = wrap_encode(Compact.encode_get_list_request(client.piid, oads, client.time_tag))

    exchange(
      client,
      :compact_get_list,
      :app,
      payload,
      &Compact.get_list_response(&1, client.piid),
      timeout
    )
  end

  @doc "Sends a DL/T 698.45—2026 COMPACT-GET Record (0x45 0x03)."
  @spec compact_get_record(t(), <<_::32>>, term(), list(), pos_integer()) ::
          {:ok, {:compact_record, Compact.compact_record()}, t()} | {:error, term(), t()}
  def compact_get_record(%__MODULE__{} = client, oad, rsd, rcsd, timeout \\ 5_000) do
    payload =
      wrap_encode(Compact.encode_get_record_request(client.piid, oad, rsd, rcsd, client.time_tag))

    cols =
      case payload do
        {:ok, _} -> length(rcsd)
        {:error, _} -> 0
      end

    exchange(
      client,
      :compact_get_record,
      :app,
      payload,
      &Compact.get_record_response(&1, client.piid, cols),
      timeout
    )
  end

  @doc "Sends a DL/T 698.45—2026 COMPACT-SET Normal (0x46 0x01)."
  @spec compact_set(t(), <<_::32>>, term(), pos_integer()) ::
          {:ok, {:dar, byte()}, t()} | {:error, term(), t()}
  def compact_set(%__MODULE__{} = client, oad, value, timeout \\ 5_000) do
    payload = wrap_encode(Compact.encode_set_request(client.piid, oad, value, client.time_tag))
    exchange(client, :compact_set, :app, payload, &Compact.set_response(&1, client.piid), timeout)
  end

  @doc "Sends a DL/T 698.45—2026 COMPACT-SET NormalList (0x46 0x02)."
  @spec compact_set_list(t(), [{<<_::32>>, term()}], pos_integer()) ::
          {:ok, {:compact_set_list, [{:dar, byte()}]}, t()} | {:error, term(), t()}
  def compact_set_list(%__MODULE__{} = client, items, timeout \\ 5_000) do
    payload = wrap_encode(Compact.encode_set_list_request(client.piid, items, client.time_tag))

    exchange(
      client,
      :compact_set_list,
      :app,
      payload,
      &Compact.set_list_response(&1, client.piid),
      timeout
    )
  end

  @doc "Sends a CONNECT-Request and returns the negotiated association parameters."
  @spec connect(t(), keyword(), pos_integer()) ::
          {:ok, {:connect, Connect.connect_result()}, t()} | {:error, term(), t()}
  def connect(%__MODULE__{} = client, opts \\ [], timeout \\ 5_000) when is_list(opts) do
    req_opts = Keyword.put_new(opts, :time_tag, client.time_tag)
    payload = wrap_encode(Connect.encode_request(client.piid, req_opts))
    exchange(client, :connect, :app, payload, &Connect.response(&1, client.piid), timeout)
  end

  @doc "Sends a RELEASE-Request to close the application association."
  @spec release(t(), pos_integer()) ::
          {:ok, {:release, byte()}, t()} | {:error, term(), t()}
  def release(%__MODULE__{} = client, timeout \\ 5_000) do
    payload = Release.encode_request(client.piid, client.time_tag)
    exchange(client, :release, :app, payload, &Release.response(&1, client.piid), timeout)
  end

  @doc "Sends a LINK-Request (:login, :heartbeat, or :logout) with a 10-byte date_time."
  @spec link_request(t(), Link.link_type(), 0..65_535, <<_::80>>, pos_integer()) ::
          {:ok, {:link, Link.response()}, t()} | {:error, term(), t()}
  def link_request(%__MODULE__{} = client, type, heartbeat, request_time, timeout \\ 5_000) do
    payload = wrap_encode(Link.encode_request(client.piid, type, heartbeat, request_time))
    exchange(client, :link, :link, payload, &Link.response(&1, client.piid), timeout)
  end

  @doc """
  Publishes a DL/T 698.45—2026 F3 message on `topic`, completing QoS 1/2 confirmation
  when the client is opened with `qos: 1` or `qos: 2`.
  """
  @spec publish(t(), String.t(), term(), keyword(), pos_integer()) ::
          {:ok, t()} | {:error, term(), t()}
  def publish(client, topic, payload, opts \\ [], timeout \\ 5_000)

  def publish(%__MODULE__{version: 2026} = client, topic, payload, opts, timeout)
      when is_binary(topic) and is_list(opts) and is_integer(timeout) and timeout > 0 do
    frame_opts =
      opts
      |> Keyword.put_new(:qos, client.qos)
      |> Keyword.put(:sequence, client.sequence)
      |> Keyword.put_new(:address, client.address)

    case PubSub.publish_frame(topic, payload, frame_opts) do
      {:ok, frame} ->
        send_oneway_2026(client, frame, timeout)

      {:error, reason} ->
        {:error, reason, client}
    end
  end

  def publish(%__MODULE__{} = client, _topic, _payload, _opts, _timeout),
    do: {:error, :unsupported_version, client}

  @doc "Subscribes to a DL/T 698.45—2026 F3 topic filter."
  @spec subscribe(t(), String.t(), keyword(), pos_integer()) ::
          {:ok, t()} | {:error, term(), t()}
  def subscribe(client, filter, opts \\ [], timeout \\ 5_000)

  def subscribe(%__MODULE__{version: 2026} = client, filter, opts, timeout)
      when is_binary(filter) and is_list(opts) and is_integer(timeout) and timeout > 0 do
    frame_opts =
      opts
      |> Keyword.put_new(:qos, client.qos)
      |> Keyword.put(:sequence, client.sequence)
      |> Keyword.put_new(:address, client.address)

    case PubSub.subscribe_frame(filter, frame_opts) do
      {:ok, frame} ->
        send_oneway_2026(client, frame, timeout)

      {:error, reason} ->
        {:error, reason, client}
    end
  end

  def subscribe(%__MODULE__{} = client, _filter, _opts, _timeout),
    do: {:error, :unsupported_version, client}

  @doc "Waits for one incoming DL/T 698.45—2026 F3 publication frame."
  @spec receive_publication(t(), pos_integer()) ::
          {:ok, publication(), t()} | {:error, term(), t()}
  def receive_publication(client, timeout \\ 5_000)

  def receive_publication(%__MODULE__{version: 2026} = client, timeout)
      when is_integer(timeout) and timeout > 0 do
    deadline = System.monotonic_time(:millisecond) + timeout
    await_publication(client, deadline)
  end

  def receive_publication(%__MODULE__{} = client, _timeout),
    do: {:error, :unsupported_version, client}

  @doc "Sends a DL/T 698.45—2026 JSON-encoded request and awaits a JSON response."
  @spec json_request(t(), term(), pos_integer()) ::
          {:ok, term(), t()} | {:error, term(), t()}
  def json_request(client, term, timeout \\ 5_000)

  def json_request(%__MODULE__{version: 2026} = client, term, timeout)
      when is_integer(timeout) and timeout > 0 do
    deadline = System.monotonic_time(:millisecond) + timeout

    with {:ok, frame} <-
           JSON.build_frame(term,
             address: client.address,
             qos: client.qos,
             sequence: client.sequence
           ),
         {:ok, client} <- maybe_flush(client),
         {:ok, client} <- send_with_qos(client, frame, deadline) do
      await_json_response(client, deadline)
    else
      {:error, :invalid_json} -> {:error, :invalid_json, client}
      {:error, reason} -> {:error, reason, close(client)}
      {:error, reason, client} -> {:error, reason, close(client)}
    end
  end

  def json_request(%__MODULE__{} = client, _term, _timeout),
    do: {:error, :unsupported_version, client}

  defp send_oneway_2026(client, frame, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout

    case send_with_qos(client, frame, deadline) do
      {:ok, next_client} -> {:ok, advance_sequence(next_client)}
      {:error, reason, next_client} -> {:error, reason, close(next_client)}
    end
  end

  defp await_publication(client, deadline) do
    remaining = deadline - System.monotonic_time(:millisecond)

    if remaining > 0 do
      receive_pub_step(client, remaining, deadline)
    else
      {:error, :timeout, client}
    end
  end

  defp receive_pub_step(client, remaining, deadline) do
    case Connection.receive_frame(client.connection, remaining) do
      {:ok, frame, conn} ->
        handle_pub_frame(%{client | connection: conn}, frame, deadline)

      {:error, :timeout, conn} ->
        {:error, :timeout, %{client | connection: conn}}

      {:error, reason, conn} ->
        {:error, reason, close(%{client | connection: conn})}
    end
  end

  defp handle_pub_frame(
         client,
         %Frame{version: 2026, management: %Management{qos: q}} = frame,
         deadline
       )
       when q in [1, 2] do
    case deliver_incoming_qos(client, frame) do
      {:delivered, delivered, next_client} ->
        handle_pub_frame(next_client, delivered, deadline)

      {:continue, next_client} ->
        await_publication(next_client, deadline)

      {:error, reason, next_client} ->
        {:error, reason, close(next_client)}
    end
  end

  defp handle_pub_frame(
         client,
         %Frame{version: 2026, control: control, pubsub: {:publish, topic}, payload: payload},
         _deadline
       ) do
    if control >>> 5 == 2 do
      case JSON.decode(payload) do
        {:ok, parsed} -> {:ok, %{topic: topic, payload: parsed, encoding: :json}, client}
        {:error, reason} -> {:error, reason, client}
      end
    else
      {:ok, %{topic: topic, payload: payload, encoding: :axdr}, client}
    end
  end

  defp handle_pub_frame(client, _other, deadline), do: await_publication(client, deadline)

  defp await_json_response(client, deadline) do
    remaining = deadline - System.monotonic_time(:millisecond)

    if remaining > 0 do
      receive_json_step(client, remaining, deadline)
    else
      {:error, :timeout, finish_timeout(client)}
    end
  end

  defp receive_json_step(client, remaining, deadline) do
    case Connection.receive_frame(client.connection, remaining) do
      {:ok, frame, conn} ->
        handle_json_frame(%{client | connection: conn}, frame, deadline)

      {:error, :timeout, conn} ->
        {:error, :timeout, finish_timeout(%{client | connection: conn})}

      {:error, reason, conn} ->
        {:error, reason, close(%{client | connection: conn})}
    end
  end

  defp handle_json_frame(
         client,
         %Frame{version: 2026, management: %Management{qos: q}} = frame,
         deadline
       )
       when q in [1, 2] do
    case deliver_incoming_qos(client, frame) do
      {:delivered, delivered, next_client} ->
        handle_json_frame(next_client, delivered, deadline)

      {:continue, next_client} ->
        await_json_response(next_client, deadline)

      {:error, reason, next_client} ->
        {:error, reason, close(next_client)}
    end
  end

  defp handle_json_frame(
         client,
         %Frame{version: 2026, control: control, pubsub: nil, payload: payload} = frame,
         deadline
       )
       when control >>> 5 == 2 do
    if address_matches?(client.address, frame.address) do
      case JSON.decode(payload) do
        {:ok, parsed} -> {:ok, parsed, advance_sequence(client)}
        {:error, reason} -> {:error, reason, close(client)}
      end
    else
      await_json_response(client, deadline)
    end
  end

  defp handle_json_frame(client, _other, deadline), do: await_json_response(client, deadline)

  defp finish_timeout(client) do
    if client.close_on_timeout, do: close(client), else: advance_sequence(client)
  end

  defp wrap_encode({:ok, binary}), do: {:ok, binary}
  defp wrap_encode({:error, _}), do: {:error, :invalid_request}

  defp extract_ok({:ok, _}, fun), do: fun.()
  defp extract_ok({:error, _}, _fun), do: []

  defp extract_number({_tag, num}) when is_number(num), do: {:ok, num}
  defp extract_number(_), do: :error

  @empty_skips %{version: 0, direction: 0, address: 0, payload: 0}

  defp exchange(client, event, service_kind, payload_result, matcher, timeout) do
    started = System.monotonic_time()

    {result, skips} =
      case payload_result do
        {:ok, payload} ->
          request(client, service_kind, payload, matcher, timeout)

        {:error, reason} ->
          {{:error, reason, client}, @empty_skips}
      end

    total_skipped = skips.version + skips.direction + skips.address + skips.payload
    {status, metadata} = telemetry_outcome(result)

    Telemetry.operation(
      [:client, event],
      started,
      status,
      metadata |> Map.put(:version, client.version) |> Map.put(:skipped_reasons, skips),
      %{skipped_frames: total_skipped},
      client.telemetry_context
    )

    result
  end

  defp telemetry_outcome({:ok, {:dar, code}, _}), do: {{:ok, nil}, %{outcome: :dar, dar: code}}

  defp telemetry_outcome({:ok, {:action, dar, _}, _}),
    do: {{:ok, nil}, %{outcome: :action, dar: dar}}

  defp telemetry_outcome({:ok, {:connect, %{result: code}}, _}),
    do: {{:ok, nil}, %{outcome: :connect, code: code}}

  defp telemetry_outcome({:ok, {:release, code}, _}),
    do: {{:ok, nil}, %{outcome: :release, code: code}}

  defp telemetry_outcome({:ok, {:link, %{result: code}}, _}),
    do: {{:ok, nil}, %{outcome: :link, code: code}}

  defp telemetry_outcome({:ok, {tag, _}, _}), do: {{:ok, nil}, %{outcome: outcome_kind(tag)}}

  defp telemetry_outcome({:error, {:remote_error, code}, _}),
    do: {{:error, :remote_error}, %{outcome: :error, code: code}}

  defp telemetry_outcome({:error, {:security_dar, code}, _}),
    do: {{:error, :security_dar}, %{outcome: :error, dar: code}}

  defp telemetry_outcome({:error, reason, _}), do: {{:error, reason}, %{outcome: :error}}

  defp outcome_kind(:then_get_list), do: :list
  defp outcome_kind(:trans_data), do: :proxy

  defp outcome_kind(tag)
       when tag in [
              :proxy_get_list,
              :proxy_get_record,
              :proxy_set_list,
              :proxy_set_then_get_list,
              :proxy_action_list,
              :proxy_action_then_get_list,
              :proxy_inner_trans
            ],
       do: :proxy

  defp outcome_kind(tag), do: tag

  @doc "Closes the client's byte connection."
  @spec close(t()) :: t()
  def close(%__MODULE__{} = client),
    do: %{client | connection: Connection.close(client.connection)}

  @doc "Returns the FollowReport and TimeTag from the latest matched response."
  @spec last_response(t()) :: map() | nil
  def last_response(%__MODULE__{} = client), do: client.last_response

  defp request(client, service_kind, payload, matcher, timeout)
       when is_integer(timeout) and timeout > 0 do
    deadline = System.monotonic_time(:millisecond) + timeout

    case maybe_protect(client, service_kind, payload) do
      {:ok, wire_payload} ->
        dispatch_request(client, service_kind, wire_payload, matcher, deadline)

      {:error, reason} ->
        # Nothing was sent on the wire; keep the connection healthy.
        {{:error, reason, client}, @empty_skips}
    end
  end

  defp request(client, _, _, _, _), do: {{:error, :invalid_request, client}, @empty_skips}

  defp dispatch_request(client, service_kind, wire_payload, matcher, deadline) do
    with {:ok, client} <- maybe_flush(client),
         frame = build_request_frame(client, service_kind, wire_payload),
         {:ok, client} <- send_possibly_fragmented(client, frame, deadline) do
      await(
        %{client | fragmenter: Fragmenter.reset(client.fragmenter)},
        service_kind,
        matcher,
        deadline,
        @empty_skips
      )
    else
      {:error, reason} -> {{:error, reason, close(client)}, @empty_skips}
      {:error, reason, client} -> {{:error, reason, close(client)}, @empty_skips}
    end
  end

  defp build_request_frame(client, service_kind, wire_payload) do
    {control, management} = request_link(client, service_kind)

    %Frame{
      version: client.version,
      control: control,
      management: management,
      address: client.address,
      payload: wire_payload
    }
  end

  defp maybe_protect(%__MODULE__{security_provider: nil}, _kind, payload), do: {:ok, payload}
  defp maybe_protect(_client, :link, payload), do: {:ok, payload}

  defp maybe_protect(
         %__MODULE__{security_provider: provider, security_options: opts},
         :app,
         payload
       ) do
    with {:ok, sec_req} <- provider.protect(payload, opts) do
      Security.encode_request(sec_req)
    end
  end

  defp send_possibly_fragmented(%__MODULE__{max_fragment_payload: nil} = client, frame, deadline) do
    send_with_qos(client, frame, deadline)
  end

  defp send_possibly_fragmented(
         %__MODULE__{max_fragment_payload: max_bytes} = client,
         frame,
         deadline
       ) do
    {:ok, fragments} = Fragmenter.split(frame, max_bytes)

    case fragments do
      [single] -> send_with_qos(client, single, deadline)
      _ -> send_fragment_sequence(client, fragments, deadline)
    end
  end

  defp send_with_qos(
         client,
         %Frame{version: 2026, management: %Management{qos: qos, sequence: seq}} = frame,
         deadline
       )
       when qos in [1, 2] do
    {_action, tracked_frame, next_qos} = QoS.track_outgoing(client.qos_state, frame)
    client = %{client | qos_state: next_qos}
    send_qos_with_retries(client, tracked_frame, seq, deadline, client.qos_retries)
  end

  defp send_with_qos(client, frame, _deadline) do
    case Connection.send_frame(client.connection, frame) do
      :ok -> {:ok, client}
      {:error, reason} -> {:error, reason, client}
    end
  end

  defp send_qos_with_retries(client, frame, seq, deadline, retries) do
    case Connection.send_frame(client.connection, frame) do
      :ok ->
        attempt_deadline = cap_deadline(deadline, client.qos_ack_timeout_ms)
        await_qos_ack(client, frame, seq, attempt_deadline, deadline, retries, [])

      {:error, reason} ->
        {:error, reason, client}
    end
  end

  defp await_qos_ack(client, frame, seq, attempt_deadline, overall_deadline, retries, deferred) do
    remaining = attempt_deadline - System.monotonic_time(:millisecond)

    if remaining > 0 do
      receive_qos_ack(
        client,
        frame,
        seq,
        remaining,
        attempt_deadline,
        overall_deadline,
        retries,
        deferred
      )
    else
      retry_or_timeout_qos(client, frame, seq, overall_deadline, retries, deferred)
    end
  end

  defp receive_qos_ack(client, frame, seq, remaining, attempt_dl, overall_dl, retries, deferred) do
    case Connection.receive_frame(client.connection, remaining) do
      {:ok, %Frame{version: 2026, management: %Management{qos: q, sequence: ^seq}} = rx, conn}
      when q in [1, 2] and (rx.control &&& 0x03) == 1 ->
        finish_qos_ack(%{client | connection: conn}, rx, deferred)

      {:ok, other, conn} ->
        await_qos_ack(
          %{client | connection: conn},
          frame,
          seq,
          attempt_dl,
          overall_dl,
          retries,
          [other | deferred]
        )

      {:error, :timeout, conn} ->
        retry_or_timeout_qos(
          %{client | connection: conn},
          frame,
          seq,
          overall_dl,
          retries,
          deferred
        )

      {:error, reason, conn} ->
        {:error, reason, %{client | connection: conn}}
    end
  end

  defp finish_qos_ack(client, rx, deferred) do
    conn = Connection.prepend_frames(client.connection, Enum.reverse(deferred))
    client = %{client | connection: conn}

    case QoS.handle_incoming(client.qos_state, rx) do
      {:acked, _seq, next_qos} ->
        {:ok, %{client | qos_state: next_qos}}

      {:send_confirm, confirm, next_qos} ->
        send_qos2_confirm(%{client | qos_state: next_qos}, confirm)
    end
  end

  defp send_qos2_confirm(client, confirm) do
    case Connection.send_frame(client.connection, confirm) do
      :ok -> {:ok, client}
      {:error, reason} -> {:error, reason, client}
    end
  end

  defp retry_or_timeout_qos(client, frame, seq, overall_deadline, retries, deferred) do
    if retries > 0 and overall_deadline - System.monotonic_time(:millisecond) > 0 do
      conn = Connection.prepend_frames(client.connection, Enum.reverse(deferred))

      send_qos_with_retries(
        %{client | connection: conn},
        frame,
        seq,
        overall_deadline,
        retries - 1
      )
    else
      {:error, :timeout, client}
    end
  end

  defp send_fragment_sequence(client, [last], deadline) do
    send_fragment_with_retries(client, last, true, deadline, client.fragment_retries)
  end

  defp send_fragment_sequence(client, [frag | rest], deadline) do
    with {:ok, client} <-
           send_fragment_with_retries(client, frag, false, deadline, client.fragment_retries) do
      send_fragment_sequence(client, rest, deadline)
    end
  end

  defp send_fragment_with_retries(client, frag, last?, deadline, retries) do
    case Connection.send_frame(client.connection, frag) do
      :ok ->
        attempt_deadline = cap_deadline(deadline, client.fragment_ack_timeout_ms)

        result =
          if last?,
            do: await_last_fragment_ack(client, frag.fragment.sequence, attempt_deadline),
            else: await_fragment_ack(client, frag.fragment.sequence, attempt_deadline)

        handle_fragment_ack_result(result, frag, last?, deadline, retries)

      {:error, reason} ->
        {:error, reason, client}
    end
  end

  defp handle_fragment_ack_result({:error, :timeout, client}, frag, last?, deadline, retries)
       when retries > 0 do
    if deadline - System.monotonic_time(:millisecond) > 0 do
      send_fragment_with_retries(client, frag, last?, deadline, retries - 1)
    else
      {:error, :timeout, client}
    end
  end

  defp handle_fragment_ack_result(other, _frag, _last?, _deadline, _retries), do: other

  defp cap_deadline(deadline, nil), do: deadline

  defp cap_deadline(deadline, attempt_ms) do
    min(deadline, System.monotonic_time(:millisecond) + attempt_ms)
  end

  defp await_last_fragment_ack(client, expected_seq, deadline) do
    remaining = deadline - System.monotonic_time(:millisecond)

    if remaining > 0 do
      receive_last_fragment_ack(client, expected_seq, deadline, remaining)
    else
      {:error, :timeout, client}
    end
  end

  defp receive_last_fragment_ack(client, expected_seq, deadline, remaining) do
    case Connection.receive_frame(client.connection, remaining) do
      {:ok, %Frame{fragment: %Fragment{type: :ack, sequence: ^expected_seq}} = frame, conn} ->
        check_ack_match(%{client | connection: conn}, frame, expected_seq, deadline, :last)

      {:ok, other_frame, conn} ->
        # Peer replied directly with an application frame without a trailing ACK; preserve it.
        {:ok, %{client | connection: Connection.prepend_frames(conn, [other_frame])}}

      {:error, reason, conn} ->
        {:error, reason, %{client | connection: conn}}
    end
  end

  defp await_fragment_ack(client, expected_seq, deadline) do
    remaining = deadline - System.monotonic_time(:millisecond)

    if remaining > 0 do
      receive_fragment_ack(client, expected_seq, deadline, remaining)
    else
      {:error, :timeout, client}
    end
  end

  defp receive_fragment_ack(client, expected_seq, deadline, remaining) do
    case Connection.receive_frame(client.connection, remaining) do
      {:ok, %Frame{fragment: %Fragment{type: :ack, sequence: ^expected_seq}} = frame, conn} ->
        check_ack_match(%{client | connection: conn}, frame, expected_seq, deadline, :more)

      {:ok, _other, conn} ->
        await_fragment_ack(%{client | connection: conn}, expected_seq, deadline)

      {:error, reason, conn} ->
        {:error, reason, %{client | connection: conn}}
    end
  end

  defp check_ack_match(client, frame, expected_seq, deadline, mode) do
    cond do
      frame.version == client.version and address_matches?(client.address, frame.address) ->
        {:ok, client}

      mode == :last ->
        await_last_fragment_ack(client, expected_seq, deadline)

      true ->
        await_fragment_ack(client, expected_seq, deadline)
    end
  end

  defp maybe_flush(%__MODULE__{flush_before_request: false} = client), do: {:ok, client}

  defp maybe_flush(%__MODULE__{flush_before_request: true} = client) do
    with {:ok, connection} <- Connection.flush(client.connection) do
      {:ok, %{client | connection: connection}}
    end
  end

  defp request_link(%{version: 2017}, :app), do: {0x43, nil}
  defp request_link(%{version: 2017}, :link), do: {0x41, nil}

  defp request_link(%{version: 2026, qos: qos, sequence: sequence}, _),
    do: {0x04, %Management{qos: qos, sequence: sequence}}

  defp await(client, service_kind, matcher, deadline, skips) do
    remaining = deadline - System.monotonic_time(:millisecond)

    if remaining > 0 do
      case Connection.receive_frame(client.connection, remaining) do
        {:ok, frame, connection} ->
          handle_frame(
            %{client | connection: connection},
            frame,
            service_kind,
            matcher,
            deadline,
            skips
          )

        {:error, :timeout, connection} ->
          handle_timeout(%{client | connection: connection}, service_kind, matcher, skips)

        {:error, reason, connection} ->
          {{:error, reason, close(%{client | connection: connection})}, skips}
      end
    else
      handle_timeout(client, service_kind, matcher, skips)
    end
  end

  defp handle_timeout(client, service_kind, matcher, skips) do
    {rescued, connection} = Connection.recover_timeout(client.connection)
    client = %{client | connection: connection}

    case match_rescued(rescued, client, service_kind, matcher, skips) do
      {:matched, outcome, next_skips} ->
        {outcome, next_skips}

      {:none, next_skips} ->
        {{:error, :timeout, finish_timeout(client)}, next_skips}
    end
  end

  defp match_rescued([], _client, _service_kind, _matcher, skips), do: {:none, skips}

  defp match_rescued([frame | rest], client, service_kind, matcher, skips) do
    case matching_response(client, frame, service_kind, matcher) do
      {:unmatched, reason} ->
        match_rescued(rest, client, service_kind, matcher, bump_skip(skips, reason))

      {:ok, result, metadata} ->
        conn = Connection.prepend_frames(client.connection, rest)
        next = %{advance_sequence(%{client | connection: conn}) | last_response: metadata}

        outcome =
          case result do
            {:remote_error, code} -> {:error, {:remote_error, code}, next}
            _ -> {:ok, result, next}
          end

        {:matched, outcome, skips}

      {:error, reason} ->
        {:matched, {:error, reason, close(client)}, skips}
    end
  end

  defp deliver_incoming_qos(client, frame) do
    case QoS.handle_incoming(client.qos_state, frame) do
      {:deliver, delivered, nil, next_qos} ->
        delivered = %{delivered | management: %{delivered.management | qos: 0}}
        {:delivered, delivered, %{client | qos_state: next_qos}}

      {:deliver, delivered, ack, next_qos} ->
        send_qos_delivery_ack(%{client | qos_state: next_qos}, delivered, ack)

      {tag, ack, next_qos} when tag in [:hold, :duplicate] ->
        send_qos_hold_ack(%{client | qos_state: next_qos}, ack)

      {:ignored, next_qos} ->
        {:continue, %{client | qos_state: next_qos}}
    end
  end

  defp send_qos_delivery_ack(client, delivered, ack) do
    case Connection.send_frame(client.connection, ack) do
      :ok ->
        delivered = %{delivered | management: %{delivered.management | qos: 0}}
        {:delivered, delivered, client}

      {:error, reason} ->
        {:error, reason, client}
    end
  end

  defp send_qos_hold_ack(client, ack) do
    case Connection.send_frame(client.connection, ack) do
      :ok -> {:continue, client}
      {:error, reason} -> {:error, reason, client}
    end
  end

  defp handle_frame(
         %__MODULE__{version: 2026} = client,
         %Frame{version: 2026, management: %Management{qos: q}} = frame,
         service_kind,
         matcher,
         deadline,
         skips
       )
       when q in [1, 2] do
    case deliver_incoming_qos(client, frame) do
      {:delivered, delivered, next_client} ->
        handle_frame(next_client, delivered, service_kind, matcher, deadline, skips)

      {:continue, next_client} ->
        await(next_client, service_kind, matcher, deadline, skips)

      {:error, reason, next_client} ->
        {{:error, reason, close(next_client)}, skips}
    end
  end

  defp handle_frame(
         client,
         %Frame{fragment: %Fragment{type: type}} = frame,
         service_kind,
         matcher,
         deadline,
         skips
       )
       when type in [:first, :middle, :last] do
    case check_link_envelope(client, frame, service_kind) do
      :ok ->
        handle_fragment(client, frame, service_kind, matcher, deadline, skips)

      {:unmatched, reason} ->
        await(client, service_kind, matcher, deadline, bump_skip(skips, reason))
    end
  end

  defp handle_frame(client, frame, service_kind, matcher, deadline, skips) do
    case matching_response(client, frame, service_kind, matcher) do
      {:unmatched, reason} ->
        await(client, service_kind, matcher, deadline, bump_skip(skips, reason))

      {:ok, result, metadata} ->
        next = %{advance_sequence(client) | last_response: metadata}

        case result do
          {:remote_error, code} -> {{:error, {:remote_error, code}, next}, skips}
          _ -> {{:ok, result, next}, skips}
        end

      {:error, reason} ->
        {{:error, reason, close(client)}, skips}
    end
  end

  defp handle_fragment(client, frame, service_kind, matcher, deadline, skips) do
    case Fragmenter.feed(client.fragmenter, frame) do
      {:continue, seq, next_frag} ->
        ack_and_await(
          %{client | fragmenter: next_frag},
          seq,
          service_kind,
          matcher,
          deadline,
          skips
        )

      {:duplicate, seq, next_frag} ->
        ack_and_await(
          %{client | fragmenter: next_frag},
          seq,
          service_kind,
          matcher,
          deadline,
          skips
        )

      {:complete, assembled, next_frag} ->
        ack_and_complete(
          %{client | fragmenter: next_frag},
          frame.fragment.sequence,
          assembled,
          service_kind,
          matcher,
          deadline,
          skips
        )

      {:error, reason, _next_frag} ->
        {{:error, reason, close(client)}, skips}
    end
  end

  defp ack_and_await(client, seq, service_kind, matcher, deadline, skips) do
    case send_link_ack(client, service_kind, seq) do
      :ok -> await(client, service_kind, matcher, deadline, skips)
      {:error, reason} -> {{:error, reason, close(client)}, skips}
    end
  end

  defp ack_and_complete(client, seq, assembled, service_kind, matcher, deadline, skips) do
    case send_link_ack(client, service_kind, seq) do
      :ok -> handle_frame(client, assembled, service_kind, matcher, deadline, skips)
      {:error, reason} -> {{:error, reason, close(client)}, skips}
    end
  end

  defp send_link_ack(client, service_kind, sequence) do
    {control, management} = request_link(client, service_kind)

    template = %Frame{
      version: client.version,
      control: control,
      management: management,
      address: client.address
    }

    with {:ok, ack} <- Fragmenter.ack_frame(template, sequence) do
      Connection.send_frame(client.connection, ack)
    end
  end

  defp advance_sequence(client) do
    %{
      client
      | piid: rem(client.piid + 1, 64),
        sequence: rem(client.sequence + 1, 256)
    }
  end

  defp bump_skip(skips, reason), do: Map.update!(skips, reason, &(&1 + 1))

  defp check_link_envelope(client, %Frame{version: version}, _service_kind)
       when version != client.version,
       do: {:unmatched, :version}

  defp check_link_envelope(client, %Frame{version: 2017} = frame, service_kind) do
    expected_control = if service_kind == :link, do: 0xC1, else: 0xC3

    cond do
      (frame.control &&& 0xC7) != expected_control -> {:unmatched, :direction}
      not address_matches?(client.address, frame.address) -> {:unmatched, :address}
      true -> :ok
    end
  end

  defp check_link_envelope(
         client,
         %Frame{version: 2026, pubsub: nil, management: %Management{qos: 0}} = frame,
         _service_kind
       ) do
    cond do
      (frame.control &&& 0xF7) not in [0x04, 0x07] -> {:unmatched, :direction}
      not address_matches?(client.address, frame.address) -> {:unmatched, :address}
      true -> :ok
    end
  end

  defp check_link_envelope(_, _, _), do: {:unmatched, :direction}

  defp matching_response(client, %Frame{fragment: nil} = frame, service_kind, matcher) do
    with :ok <- check_link_envelope(client, frame, service_kind),
         {:ok, apdu} <- maybe_unprotect(client, frame.payload) do
      case matcher.(apdu) do
        :unmatched -> {:unmatched, :payload}
        other -> other
      end
    end
  end

  defp matching_response(_, _, _, _), do: {:unmatched, :direction}

  defp maybe_unprotect(
         %__MODULE__{security_provider: provider, security_options: opts},
         <<0x90, _::binary>> = payload
       )
       when not is_nil(provider) do
    with {:ok, sec_resp} <- Security.decode_response(payload) do
      case sec_resp.body do
        {:dar, code} -> {:error, {:security_dar, code}}
        _ -> provider.unprotect(sec_resp, opts)
      end
    end
  end

  defp maybe_unprotect(_client, payload), do: {:ok, payload}

  defp address_matches?(%Address{type: :single} = expected, actual), do: expected == actual

  defp address_matches?(
         %Address{type: :wildcard, logical: logical, client: client, server: pattern},
         %Address{type: :single, logical: logical, client: client, server: server}
       )
       when byte_size(pattern) == byte_size(server) do
    wildcard_bytes_match?(pattern, server)
  end

  defp address_matches?(_, _), do: false

  defp wildcard_bytes_match?(<<>>, <<>>), do: true

  defp wildcard_bytes_match?(
         <<ph::4, pl::4, prest::binary>>,
         <<sh::4, sl::4, srest::binary>>
       ) do
    nibble_match?(ph, sh) and nibble_match?(pl, sl) and wildcard_bytes_match?(prest, srest)
  end

  defp nibble_match?(0xA, _), do: true
  defp nibble_match?(a, b), do: a == b
end
