# ExDlt69845

[![CI](https://github.com/Ultraluv/ex_dlt698_45/actions/workflows/ci.yml/badge.svg)](https://github.com/Ultraluv/ex_dlt698_45/actions/workflows/ci.yml)
[![Hex.pm](https://img.shields.io/hexpm/v/ex_dlt698_45.svg)](https://hex.pm/packages/ex_dlt698_45)
[![HexDocs](https://img.shields.io/badge/hex-docs-blue.svg)](https://hexdocs.pm/ex_dlt698_45)

纯 Elixir 实现的 DL/T 698.45 通信库，提供 2017 和 2026 两版的帧编解码、流式拆帧、链路分帧重组、2026 QoS 1/2、TCP/串口/内存虚拟总线传输、OTP 会话进程、TCP 服务端，以及完整 A-XDR 应用服务（LINK、CONNECT/RELEASE、GET/SET/ACTION、ThenGet、REPORT、PROXY、SECURITY 外层编解码）。协议实现无 NIF，生产运行时依赖仅为 Telemetry。

## 安装

要求 Elixir `~> 1.15`。在 `mix.exs` 中添加依赖：

```elixir
def deps do
  [
    {:ex_dlt698_45, "~> 0.1.0"}
  ]
end
```

## 使用

### 通过 TCP 读取属性

下面的例子采用 2026 点对点 A-XDR 和 QoS 0，适用于已具备预设应用连接、可直接接收普通 GET 的对端。地址使用服务器地址的线序字节（也可用 `Address.from_string/2` 按人读大端十六进制构造）。2017 客户端的选项为 `version: 2017`，也是默认值。

```elixir
alias ExDlt69845.Client
alias ExDlt69845.Frame.Address

address = %Address{server: <<0x25, 0x94, 0x48, 0x04, 0x23, 0x24>>, client: 0}
{:ok, client} = Client.open({"127.0.0.1", 6980}, address, version: 2026)

case Client.get(client, <<0, 0, 2, 0>>, 2_000) do
  {:ok, {:data, value}, client} ->
    IO.inspect(value)
    Client.close(client)

  {:ok, {:dar, code}, client} ->
    IO.inspect(code)
    Client.close(client)

  {:error, reason, client} ->
    IO.inspect(reason)
    Client.close(client)
end
```

在同一进程内串行使用连接，并在下一次调用中传入上次返回的状态。`Client` 支持单地址与通配地址，提供：

- 连接与链路：`link_request/5`、`connect/3`、`release/2`、`set_time_tag/2`
- 读取：`get/3`、`get_scaled/4`、`get_list/3`、`get_record/5`、`get_record_list/3`、`get_next/3`、`get_all_next/3`、`get_md5/3`
- 写入与操作：`set/4`、`set_list/3`、`set_then_get/3`、`action/4`、`action_list/3`、`action_then_get/3`
- 全套代理（`0x01`–`0x08`）：`proxy_get_list/4`、`proxy_get_record/7`、`proxy_set_list/4`、`proxy_set_then_get_list/4`、`proxy_action_list/4`、`proxy_action_then_get_list/4`、`proxy_trans_command/7`、`proxy_inner_trans_command/3`
- 2026 专属：`compact_get/3`、`compact_get_list/3`、`compact_get_record/5`、`compact_set/4`、`compact_set_list/3`、`json_request/3`、`publish/5`、`subscribe/4`、`receive_publication/2`

`Client` 内置链路层分帧发送（`:max_fragment_payload`、`:fragment_retries`）与自动重组 ACK（`Link.Fragmenter`）、2026 QoS 0/1/2 收发确认（`:qos`、`:qos_retries`、`Link.QoS`）、可选透明安全保护（`:security_provider`）、可选请求 `TimeTag` 以及串口友好防杂音/断帧恢复；`Client.last_response/1` 返回最近匹配响应中的普通或记录型 FollowReport 和 TimeTag；`ExDlt69845.DAR` 提供标准 DAR 码名称映射。

### 使用 OTP 会话进程（`Session`）

多进程共享同一连接、需要非阻塞调用（`active: true` + `:busy` 保护）、定时 LINK 心跳、主动上报（`poll_report/2`）或断线恢复时，使用 `ExDlt69845.Session`：

```elixir
alias ExDlt69845.Session
alias ExDlt69845.Frame.Address

{:ok, address} = Address.from_string("123456789012")

{:ok, session} =
  Session.start_link(
    target: {"127.0.0.1", 6980},
    address: address,
    heartbeat_interval_ms: 30_000,
    stop_on_close: true
  )

{:ok, {:scaled, hz, info}} = Session.get_scaled(session, "200F0200")
# 需要手动重连时也可调用 Session.reconnect(session)
```

`APDU.Data` 提供完整 A-XDR 基础与记录描述符类型的编解码，包括位串、字符串、整数、浮点、固定日期时间、数组、结构，以及 ROAD、TI、TSA、Scaler_Unit、Region、RSD、CSD、MS、SID、SID_MAC、COMDCB、RCSD、VQDS 等类型。其他应用服务可用 `Connection.send_frame/2` 与 `Connection.receive_frame/2` 直接收发两版帧。连接层会保留 TCP 半帧，按顺序交付粘在一起的多帧。

### 直接编解码

解码通过控制域的 bit2 选择帧格式。编解码处理长度、HCS、FCS 和加减 `0x33` 的扰码。

```elixir
alias ExDlt69845.Frame
alias ExDlt69845.Frame.Management

# 2017 普通读取请求。payload 是原始 APDU。
tx = Base.decode16!("6817004305259448042324000EFC05010100000200005FDA16")
{:ok, %Frame{version: 2017} = frame} = ExDlt69845.decode_frame(tx)
{:ok, ^tx} = ExDlt69845.encode_frame(frame)

# 2026 A-XDR 请求，F1 地址选项由 address 字段自动生成。
request = %Frame{
  version: 2026,
  control: 0x04,
  management: %Management{sequence: 1},
  address: %Frame.Address{server: <<0x25, 0x94, 0x48, 0x04, 0x23, 0x24>>},
  payload: <<0x05, 0x01, 0x01, 0, 0, 2, 0, 0>>
}

{:ok, wire} = ExDlt69845.encode_frame(request)
{:ok, ^request} = ExDlt69845.decode_frame(wire)
```

- `encode_frame/1` 输入 `%Frame{}`，输出从 `68` 到 `16` 的二进制。调用方或 `Transport.Serial` 可按串行链路要求添加四个 `FE` 前导字节。
- `decode_frame/1` 输入单个完整二进制帧，可带 `FE` 前导字节。失败返回 `{:error, reason}`，例如 `:incomplete_frame`、`:trailing_data`、`:checksum_header` 或 `:checksum_frame`。
- 地址字节按线序传入（或用 `Address.from_string/2` 转换）。2017 版逻辑地址取值为 0～3。2026 版非广播地址的逻辑地址占独立的尾部字节，广播使用 `server: <<0xAA>>, logical: nil`。
- 2017 版的 `fragment` 与控制域 bit5 对应。2026 版的 `address`、`fragment`、`pubsub` 分别生成 F1、F2、F3，选项按标志顺序写入。发布主题允许使用 §6.3.4.3.2 的 `/` 层级分隔符。
- 2017 版长度以字节为单位。2026 版默认也以字节为单位，显式设置 `length_unit: :kilobytes` 时，协议长度须为 1024 字节的整数倍。
- 底层 `Connection` 保留原始帧负载；链路分帧重组与 2026 QoS 1/2 已集成至 `Client`/`Session`（亦可直接使用 `Link.Fragmenter`、`Link.QoS`、`PubSub`、`Codec.JSON` 与 `APDU.Compact`）。

## 项目结构

| 模块 | 职责 |
| --- | --- |
| `Codec`、`Codec.V2017`、`Codec.V2026`、`Codec.JSON` | 单帧、校验、两版地址/帧选项与零依赖 2026 JSON 编解码 |
| `Framer`、`Link.Fragmenter`、`Link.QoS`、`PubSub` | 流式拆帧、帧长上限、坏帧重同步、12 位序号分帧重组、2026 QoS 1/2 状态机与 F3 发布/订阅主题匹配 |
| `Transport`、`Transport.TCP`、`Transport.Serial`、`Transport.Virtual`、`VirtualBus` | 字节通道行为、OTP TCP、无 NIF 串口前导/RS-485 适配与纯内存多点虚拟总线 |
| `Connection`、`Session`、`Server` | 帧收发、主被动双模式 OTP 会话（心跳/重连/QoS/PubSub/上报）及带连接治理、写保护、QoS 1/2 与 F3 PubSub 扇出的 TCP 服务端 |
| `Client`、`DAR`、`ObjectId`、`Query`、`Mix.Tasks.Dlt698`、`SecurityProvider`、`APDU.*` | 双版本全套应用服务（含全 8 项 PROXY 与 2026 COMPACT）、`NaiveDateTime` 互转、标准 OAD 字典/倍率换算与报文诊断 CLI |

## Telemetry

每次调用编码、解码、传输或服务请求，无论成功或失败，均发出对应脱敏事件；原始报文抓包（`[:raw_frame]`）默认关闭，按需开启后对写/认证/安全/未知报文自动脱敏。

| 事件 | Measurements | Metadata |
| --- | --- | --- |
| `[:ex_dlt698_45, :frame, :encode / :decode]` | `count`、`duration`、`byte_size` | `version`、`result`、`reason` |
| `[:ex_dlt698_45, :framer, :discard]` | 噪声字节数、丢弃的半帧字节数、按原因统计的坏帧数 | `trigger` |
| `[:ex_dlt698_45, :transport, :open / :read / :write / :close]` | `count`、`duration`，读写含 `byte_size` | `transport`、`result`、`reason` + `:telemetry_context` |
| `[:ex_dlt698_45, :client, <op>]` | `count`、`duration`、`skipped_frames` | `version`、`result`、`reason`、`outcome`、`skipped_reasons`、原始结果码 + `:telemetry_context` |
| `[:ex_dlt698_45, :server, :service]` | `count`、`duration` | `version`、`result`、`reason` + `:telemetry_context` |
| `[:ex_dlt698_45, :virtual_bus, :broadcast]` | `count`、`bytes`、`recipients`、`endpoints` | `bus_pid`、`sender_pid`（需 `telemetry: true`） |
| `[:ex_dlt698_45, :raw_frame]` | `byte_size` | `direction`、`transport`、`bytes`（敏感帧为 `:redacted`）、`redacted?`（需 `Telemetry.set_raw_frame/1` 或 `set_raw_frame_owner/1`） |

其中 `<op>` 覆盖 `:get`、`:get_list`、`:get_record`、`:get_record_list`、`:get_next`、`:get_md5`、`:set`、`:set_list`、`:set_then_get`、`:action`、`:action_list`、`:action_then_get`、`:proxy_get_list`、`:proxy_get_record`、`:proxy_set_list`、`:proxy_set_then_get_list`、`:proxy_action_list`、`:proxy_action_then_get_list`、`:proxy_trans_command`、`:proxy_inner_trans_command`、`:compact_get`、`:compact_get_list`、`:compact_get_record`、`:compact_set`、`:compact_set_list`、`:connect`、`:release`、`:link`。`duration` 为系统原生时间单位，可用 `System.convert_time_unit/3` 转换。

## 验证与示例

质量与测试检查命令：

```sh
mix deps.get
mix format --check-formatted
mix compile --warnings-as-errors
mix credo --strict
mix dialyzer
mix docs --warnings-as-errors
mix test --cover
```

2017 版使用实报文及附录 D 规范向量；2026 普通 GET 和列表 GET 使用正式版附录 D.3.1、D.3.2 的 APDU 和独立计算校验的帧包装。TCP 集成测试位于 `test/ex_dlt698_45/transport/`、`test/ex_dlt698_45/session_server_test.exs` 与 `test/ex_dlt698_45/v2026_integration_test.exs`，使用本机回环地址和临时端口。

可直接运行随附示例脚本与命令行规约工具 `mix dlt698`：

```sh
mix run examples/tcp_demo.exs
mix run examples/decode_frame.exs
mix dlt698 -i 20000201
mix dlt698 -s 电压
mix dlt698 -p 200F0200 -v 2026
mix dlt698 -u "6817004305259448042324000EFC05010100000200005FDA16"
```

真实硬件 ESAM/国密加密驱动与实体 2017/2026 电表实机互操作联调由宿主业务按具体设备接入验证。
