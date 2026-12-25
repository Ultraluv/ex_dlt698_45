defmodule Mix.Tasks.Dlt698 do
  @shortdoc "CLI tools for DL/T 698.45 (2017 & 2026)"
  @moduledoc """
  Command-line analysis and query tool for DL/T 698.45.

  ## Usage

      mix dlt698 [options]

  ## Options

      -i, --info <OAD>       Query metadata for a standard OAD/OI (e.g. -i 20000200 or -i 200F)
      -s, --search <TEXT>    Search standard OADs by keyword (e.g. -s 电压)
      -p, --pack <OAD>       Generate a sample GET-RequestNormal frame
      -u, --unpack <HEX>     Decode and inspect a raw 2017/2026 hex frame
      -v, --version <VER>    Protocol version for --pack: 2017 (default) or 2026
      -a, --address <ADDR>   Meter address for --pack (default: 123456789012)
      -h, --help             Show help
  """
  use Mix.Task

  alias ExDlt69845.Query

  @impl true
  def run(args) do
    {opts, rest, _invalid} =
      OptionParser.parse(args,
        switches: [
          info: :string,
          search: :string,
          pack: :string,
          unpack: :string,
          version: :integer,
          address: :string,
          help: :boolean
        ],
        aliases: [
          i: :info,
          s: :search,
          p: :pack,
          u: :unpack,
          v: :version,
          a: :address,
          h: :help
        ]
      )

    dispatch(opts, rest)
  end

  defp dispatch(opts, rest) do
    cond do
      opts[:help] -> print_help()
      oad = opts[:info] -> Query.show_info(oad)
      keyword = opts[:search] -> run_search(keyword)
      oad = opts[:pack] -> run_pack(oad, opts)
      hex = opts[:unpack] -> run_unpack(hex, rest)
      rest != [] -> Query.inspect_frame(Enum.join(rest, " "))
      true -> print_help()
    end
  end

  defp run_search(keyword) do
    results = Query.search(keyword)
    IO.puts("\n共找到 #{length(results)} 个匹配的对象标识:")
    IO.puts(String.duplicate("-", 72))
    IO.puts(String.pad_trailing("OAD (Hex)", 14) <> String.pad_trailing("单位", 10) <> "名称")
    IO.puts(String.duplicate("-", 72))

    for r <- results do
      IO.puts(
        String.pad_trailing(r.oad_hex, 14) <> String.pad_trailing(r.unit || "-", 10) <> r.name
      )
    end

    IO.puts(String.duplicate("-", 72) <> "\n")
  end

  defp run_pack(oad, opts) do
    version = Keyword.get(opts, :version, 2017)
    address = Keyword.get(opts, :address, "123456789012")
    Query.show_info(oad)

    case Query.pack_get_request(address, oad, version: version, preamble_count: 4) do
      {:ok, wire} ->
        hex =
          wire
          |> :binary.bin_to_list()
          |> Enum.map_join(" ", fn b ->
            b |> Integer.to_string(16) |> String.pad_leading(2, "0") |> String.upcase()
          end)

        IO.puts("生成 #{version} 测试 GET 报文:\n#{hex}\n")

      {:error, reason} ->
        IO.puts(:stderr, "打包失败: #{inspect(reason)}")
    end
  end

  defp run_unpack(hex, rest) do
    full_hex = if rest != [], do: hex <> " " <> Enum.join(rest, " "), else: hex
    Query.inspect_frame(full_hex)
  end

  defp print_help do
    IO.puts("""
    ========================================================
         DL/T 698.45 (2017 & 2026) 规约分析工具 (ex_dlt698_45)
    ========================================================
    用法: mix dlt698 [选项]

    选项:
      -i, --info <OAD>       查询标准对象信息 (例如: -i 20000200 或 -i 200F)
      -s, --search <关键词>  搜索对象标识 (例如: -s 电压, -s 电能)
      -p, --pack <OAD>       生成测试 GET 报文 (可配 -v 2017|2026 -a <地址>)
      -u, --unpack <HEX>     深度解析十六进制报文
      -h, --help             显示帮助信息
    """)
  end
end
