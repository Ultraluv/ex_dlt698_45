defmodule ExDlt69845.Query do
  @moduledoc """
  Inspection, diagnostic, and metadata query helpers for DL/T 698.45 (2017 & 2026).

  Provides:
  * `info/1` and `show_info/1` — OAD metadata lookup and formatted printing
  * `search/1` — keyword search across standard OADs
  * `pack_get_request/3` — generate sample 2017/2026 GET frames for testing
  * `inspect_frame/1` — deep visual breakdown of raw hex or binary frames
  """
  alias ExDlt69845.APDU.Get
  alias ExDlt69845.{Codec, Frame, ObjectId}
  alias ExDlt69845.Frame.{Address, Management}

  @doc "Looks up metadata for a standard OAD."
  @spec info(binary() | non_neg_integer() | String.t()) ::
          {:ok, ObjectId.Info.t()} | {:error, :unknown_oad}
  def info(oad), do: ObjectId.lookup(oad)

  @doc "Searches standard OAD entries by keyword."
  @spec search(String.t()) :: [map()]
  def search(keyword) when is_binary(keyword) do
    keyword
    |> ObjectId.search()
    |> Enum.map(fn info ->
      %{
        oad: info.oad,
        oad_hex: "0x" <> Base.encode16(info.oad),
        name: info.name,
        category: info.category,
        scaler: info.scaler,
        unit: info.unit,
        data_type: info.data_type,
        rdwr: info.rdwr
      }
    end)
  end

  @doc "Prints formatted OAD metadata to stdout."
  @spec show_info(binary() | non_neg_integer() | String.t()) :: :ok | {:error, :unknown_oad}
  def show_info(oad) do
    case info(oad) do
      {:ok, info} ->
        hex = Base.encode16(info.oad)
        <<oi::binary-size(2), attr, idx>> = info.oad

        IO.puts("""
        ----------------- DL/T 698.45 对象信息 -----------------
         OAD      : 0x#{hex} (OI=#{Base.encode16(oi)}, 属性=#{attr}, 索引=#{idx})
         名称     : #{info.name}
         分类     : #{info.category}
         数据类型 : #{info.data_type}
         换算/单位: 10^#{info.scaler} #{info.unit || "无"}
         读写属性 : #{if info.rdwr == :rw, do: "读写 (rw)", else: "只读 (ro)"}
        --------------------------------------------------------
        """)

        :ok

      {:error, reason} ->
        IO.puts("未找到标准对象标识: #{inspect(oad)}")
        {:error, reason}
    end
  end

  @doc "Packs a sample 2017 or 2026 GET-RequestNormal wire frame for the given OAD."
  @spec pack_get_request(String.t(), binary() | non_neg_integer() | String.t(), keyword()) ::
          {:ok, binary()} | {:error, atom()}
  def pack_get_request(address_str, oad_input, opts \\ []) do
    version = Keyword.get(opts, :version, 2017)
    piid = Keyword.get(opts, :piid, 1)
    preamble_count = Keyword.get(opts, :preamble_count, 0)

    with true <- version in [2017, 2026],
         true <- is_integer(piid) and piid in 0..63,
         true <- is_integer(preamble_count) and preamble_count >= 0,
         {:ok, address} <- Address.from_string(address_str),
         {:ok, oad} <- ObjectId.normalize_oad(oad_input) do
      frame =
        case version do
          2017 ->
            %Frame{
              version: 2017,
              control: 0x43,
              address: address,
              payload: Get.request(piid, oad)
            }

          2026 ->
            %Frame{
              version: 2026,
              control: 0x04,
              management: %Management{qos: 0, sequence: 0},
              address: address,
              payload: Get.request(piid, oad)
            }
        end

      with {:ok, wire} <- Codec.encode(frame) do
        {:ok, :binary.copy(<<0xFE>>, preamble_count) <> wire}
      end
    else
      false -> {:error, :invalid_option}
      error -> error
    end
  end

  @doc "Decodes and prints a human-readable breakdown of a hex string or binary frame."
  @spec inspect_frame(binary() | String.t()) :: {:ok, Frame.t()} | {:error, atom()}
  def inspect_frame(input) when is_binary(input) do
    binary = normalize_bytes(input)

    case Codec.decode(binary) do
      {:ok, %Frame{} = frame} ->
        print_frame(binary, frame)
        {:ok, frame}

      {:error, reason} ->
        IO.puts("报文解析失败: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp normalize_bytes(input) do
    if String.printable?(input) do
      clean = input |> String.replace(~r/\s+/, "") |> String.upcase()

      case Base.decode16(clean) do
        {:ok, bytes} -> bytes
        :error -> input
      end
    else
      input
    end
  end

  defp print_frame(binary, %Frame{} = frame) do
    addr_str =
      case frame.address do
        nil ->
          "无"

        %Address{} = addr ->
          "#{Address.to_string(addr)} (type=#{addr.type}, logical=#{inspect(addr.logical)}, ca=#{addr.client})"
      end

    IO.puts("""
    ================ DL/T 698.45 报文解析 ================
     协议版本 : #{frame.version}
     原始长度 : #{byte_size(binary)} 字节 (单位: #{frame.length_unit})
     控制域 C : 0x#{hex_byte(frame.control)}
     地址域   : #{addr_str}
     管理域   : #{inspect(frame.management)}
     分帧域   : #{inspect(frame.fragment)}
     发布订阅 : #{inspect(frame.pubsub)}
     APDU摘要 : #{summarize_apdu(frame.payload)}
     APDU Hex : #{format_hex(frame.payload)}
    ======================================================
    """)
  end

  defp summarize_apdu(<<0x01, _::binary>>), do: "LINK-Request (0x01)"
  defp summarize_apdu(<<0x81, _::binary>>), do: "LINK-Response (0x81)"
  defp summarize_apdu(<<0x02, _::binary>>), do: "CONNECT-Request (0x02)"
  defp summarize_apdu(<<0x82, _::binary>>), do: "CONNECT-Response (0x82)"
  defp summarize_apdu(<<0x03, _::binary>>), do: "RELEASE-Request (0x03)"
  defp summarize_apdu(<<0x83, _::binary>>), do: "RELEASE-Response (0x83)"
  defp summarize_apdu(<<0x84, _::binary>>), do: "RELEASE-Notification (0x84)"

  defp summarize_apdu(<<0x05, 1, piid, oad::binary-size(4), _::binary>>),
    do: "GET-RequestNormal (piid=#{piid}, #{describe_oad(oad)})"

  defp summarize_apdu(<<0x85, 1, piid, oad::binary-size(4), _::binary>>),
    do: "GET-ResponseNormal (piid=#{piid}, #{describe_oad(oad)})"

  defp summarize_apdu(<<0x05, 2, piid, _::binary>>), do: "GET-RequestNormalList (piid=#{piid})"
  defp summarize_apdu(<<0x85, 2, piid, _::binary>>), do: "GET-ResponseNormalList (piid=#{piid})"

  defp summarize_apdu(<<0x05, 3, piid, oad::binary-size(4), _::binary>>),
    do: "GET-RequestRecord (piid=#{piid}, #{describe_oad(oad)})"

  defp summarize_apdu(<<0x85, 3, piid, oad::binary-size(4), _::binary>>),
    do: "GET-ResponseRecord (piid=#{piid}, #{describe_oad(oad)})"

  defp summarize_apdu(<<0x06, sub, piid, _::binary>>),
    do: "SET-Request (sub=#{sub}, piid=#{piid})"

  defp summarize_apdu(<<0x86, sub, piid, _::binary>>),
    do: "SET-Response (sub=#{sub}, piid=#{piid})"

  defp summarize_apdu(<<0x07, sub, piid, _::binary>>),
    do: "ACTION-Request (sub=#{sub}, piid=#{piid})"

  defp summarize_apdu(<<0x87, sub, piid, _::binary>>),
    do: "ACTION-Response (sub=#{sub}, piid=#{piid})"

  defp summarize_apdu(<<0x08, sub, piid, _::binary>>),
    do: "REPORT-Response (sub=#{sub}, piid=#{piid})"

  defp summarize_apdu(<<0x88, sub, piid, _::binary>>),
    do: "REPORT-Notification (sub=#{sub}, piid=#{piid})"

  defp summarize_apdu(<<0x09, sub, piid, _::binary>>),
    do: "PROXY-Request (sub=#{sub}, piid=#{piid})"

  defp summarize_apdu(<<0x89, sub, piid, _::binary>>),
    do: "PROXY-Response (sub=#{sub}, piid=#{piid})"

  defp summarize_apdu(<<0x10, _::binary>>), do: "SECURITY-Request (0x10)"
  defp summarize_apdu(<<0x90, _::binary>>), do: "SECURITY-Response (0x90)"

  defp summarize_apdu(<<0x45, sub, piid, _::binary>>),
    do: "COMPACT-GET-Request (sub=#{sub}, piid=#{piid})"

  defp summarize_apdu(<<0xC5, sub, piid, _::binary>>),
    do: "COMPACT-GET-Response (sub=#{sub}, piid=#{piid})"

  defp summarize_apdu(<<0x46, sub, piid, _::binary>>),
    do: "COMPACT-SET-Request (sub=#{sub}, piid=#{piid})"

  defp summarize_apdu(<<0xC6, sub, piid, _::binary>>),
    do: "COMPACT-SET-Response (sub=#{sub}, piid=#{piid})"

  defp summarize_apdu(<<0x49, sub, piid, _::binary>>),
    do: "COMPACT-PROXY-Request (sub=#{sub}, piid=#{piid})"

  defp summarize_apdu(<<0xC9, sub, piid, _::binary>>),
    do: "COMPACT-PROXY-Response (sub=#{sub}, piid=#{piid})"

  defp summarize_apdu(<<0xEE, piid, code, _::binary>>),
    do: "ERROR-Response (piid=#{piid}, code=#{code})"

  defp summarize_apdu(<<>>), do: "空负载"
  defp summarize_apdu(<<tag, _::binary>>), do: "自定义/未知负载 (首字节 0x#{hex_byte(tag)})"

  defp describe_oad(oad) do
    hex = Base.encode16(oad)

    case ObjectId.lookup(oad) do
      {:ok, info} -> "OAD=0x#{hex} #{info.name}"
      {:error, _} -> "OAD=0x#{hex}"
    end
  end

  defp hex_byte(b),
    do: b |> Integer.to_string(16) |> String.pad_leading(2, "0") |> String.upcase()

  defp format_hex(binary) do
    binary
    |> :binary.bin_to_list()
    |> Enum.map_join(" ", &hex_byte/1)
  end
end
