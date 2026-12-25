# Changelog

## 0.1.0 (2026-12-25)

### Added
- Dual-version DL/T 698.45 (2017 & 2026) link framing, CRC-16/X.25 HCS/FCS, `±0x33` scrambling, and streaming `Framer` with `frame_timeout/1` partial-frame rescue.
- Full A-XDR `APDU.Data` codec (tags 0–97 including `RSD`, `CSD`, `MS`, `SID`, `SID_MAC`, `COMDCB`, `RCSD`, `VQDS`) with nesting depth/length bounds and `date_time`/`date_time_s` <-> `NaiveDateTime` conversion helpers.
- Application service codecs and client APIs: `LINK`, `CONNECT`, `RELEASE`, `GET` (`Normal`/`NormalList`/`Record`/`RecordList`/`Next`/`get_all_next`/`MD5`/`get_scaled`), `SET` (`Normal`/`NormalList`/`ThenGetNormalList`), `ACTION` (`Normal`/`NormalList`/`ThenGetNormalList`), `REPORT`, all 8 `PROXY` sub-services (`0x01`–`0x08`), 2026 `APDU.Compact` (`COMPACT-GET`/`COMPACT-SET`/`COMPACT-PROXY`), zero-dependency 2026 `Codec.JSON`, optional request `TimeTag`, and `SECURITY` + pluggable `SecurityProvider`.
- Link-layer fragmentation/reassembly with configurable per-fragment retries (`Link.Fragmenter`), DL/T 698.45—2026 QoS 1/2 three-step state machine (`Link.QoS`) integrated into `Client`/`Session`/`Server`, and 2026 F3 Publish/Subscribe (`PubSub`) with wildcard matching and `Server` fan-out.
- Pluggable transports: `Transport.TCP`, NIF-free `Transport.Serial` (with `4×0xFE` preamble, RS-485 hooks, and `flush/1`), and hardware-free multi-drop `VirtualBus` / `Transport.Virtual`.
- OTP `Session` (`GenServer` with passive/active worker modes, `:busy` protection, heartbeats, `reconnect/2`, `:stop_on_close`, and `REPORT` polling) and `Server` (address filtering, `max_clients`, `idle_timeout_ms`, write modes, and sanitized `state/1`).
- Standard OAD dictionary (`ObjectId`), human-readable `Address.from_string/2`, `Query` diagnostics, and `mix dlt698` CLI task.
- Production Telemetry including zero-overhead on-demand redacted raw capture (`set_raw_frame_owner/1`), `:telemetry_context`, and mismatch reason breakdown.
- Deterministic fuzzing suite (`FuzzTest`) and Annex D specification vector regression suite.
