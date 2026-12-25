defmodule ExDlt69845.ObjectId.Info do
  @moduledoc "Metadata entry for a standard DL/T 698.45 OAD."
  @enforce_keys [:oad, :oi, :name, :category]
  defstruct [:oad, :oi, :name, :category, scaler: 0, unit: nil, data_type: :unknown, rdwr: :ro]

  @type t :: %__MODULE__{
          oad: <<_::32>>,
          oi: <<_::16>>,
          name: String.t(),
          category: atom(),
          scaler: integer(),
          unit: String.t() | nil,
          data_type: atom(),
          rdwr: :ro | :rw
        }
end

defmodule ExDlt69845.ObjectId do
  @moduledoc """
  Standard DL/T 698.45 OI/OAD metadata dictionary, keyword search, and
  Scaler_Unit / CT / PT physical value conversion helpers.
  """

  alias ExDlt69845.ObjectId.Info

  @catalog [
    # 电能量 (Class 1)
    %Info{
      oad: <<0x00, 0x00, 0x02, 0x00>>,
      oi: <<0x00, 0x00>>,
      name: "组合有功电能",
      category: :energy,
      scaler: -2,
      unit: "kWh",
      data_type: :double_long_unsigned,
      rdwr: :ro
    },
    %Info{
      oad: <<0x00, 0x10, 0x02, 0x00>>,
      oi: <<0x00, 0x10>>,
      name: "正向有功电能",
      category: :energy,
      scaler: -2,
      unit: "kWh",
      data_type: :double_long_unsigned,
      rdwr: :ro
    },
    %Info{
      oad: <<0x00, 0x11, 0x02, 0x00>>,
      oi: <<0x00, 0x11>>,
      name: "A相正向有功电能",
      category: :energy,
      scaler: -2,
      unit: "kWh",
      data_type: :double_long_unsigned,
      rdwr: :ro
    },
    %Info{
      oad: <<0x00, 0x12, 0x02, 0x00>>,
      oi: <<0x00, 0x12>>,
      name: "B相正向有功电能",
      category: :energy,
      scaler: -2,
      unit: "kWh",
      data_type: :double_long_unsigned,
      rdwr: :ro
    },
    %Info{
      oad: <<0x00, 0x13, 0x02, 0x00>>,
      oi: <<0x00, 0x13>>,
      name: "C相正向有功电能",
      category: :energy,
      scaler: -2,
      unit: "kWh",
      data_type: :double_long_unsigned,
      rdwr: :ro
    },
    %Info{
      oad: <<0x00, 0x20, 0x02, 0x00>>,
      oi: <<0x00, 0x20>>,
      name: "反向有功电能",
      category: :energy,
      scaler: -2,
      unit: "kWh",
      data_type: :double_long_unsigned,
      rdwr: :ro
    },
    %Info{
      oad: <<0x00, 0x30, 0x02, 0x00>>,
      oi: <<0x00, 0x30>>,
      name: "组合无功1电能",
      category: :energy,
      scaler: -2,
      unit: "kvarh",
      data_type: :double_long,
      rdwr: :ro
    },
    %Info{
      oad: <<0x00, 0x40, 0x02, 0x00>>,
      oi: <<0x00, 0x40>>,
      name: "组合无功2电能",
      category: :energy,
      scaler: -2,
      unit: "kvarh",
      data_type: :double_long,
      rdwr: :ro
    },
    %Info{
      oad: <<0x00, 0x50, 0x02, 0x00>>,
      oi: <<0x00, 0x50>>,
      name: "第一象限无功电能",
      category: :energy,
      scaler: -2,
      unit: "kvarh",
      data_type: :double_long_unsigned,
      rdwr: :ro
    },
    %Info{
      oad: <<0x00, 0x60, 0x02, 0x00>>,
      oi: <<0x00, 0x60>>,
      name: "第二象限无功电能",
      category: :energy,
      scaler: -2,
      unit: "kvarh",
      data_type: :double_long_unsigned,
      rdwr: :ro
    },
    %Info{
      oad: <<0x00, 0x70, 0x02, 0x00>>,
      oi: <<0x00, 0x70>>,
      name: "第三象限无功电能",
      category: :energy,
      scaler: -2,
      unit: "kvarh",
      data_type: :double_long_unsigned,
      rdwr: :ro
    },
    %Info{
      oad: <<0x00, 0x80, 0x02, 0x00>>,
      oi: <<0x00, 0x80>>,
      name: "第四象限无功电能",
      category: :energy,
      scaler: -2,
      unit: "kvarh",
      data_type: :double_long_unsigned,
      rdwr: :ro
    },
    # 最大需量 (Class 2)
    %Info{
      oad: <<0x10, 0x10, 0x02, 0x00>>,
      oi: <<0x10, 0x10>>,
      name: "正向有功最大需量及发生时间",
      category: :demand,
      scaler: -4,
      unit: "kW",
      data_type: :array,
      rdwr: :ro
    },
    %Info{
      oad: <<0x10, 0x20, 0x02, 0x00>>,
      oi: <<0x10, 0x20>>,
      name: "反向有功最大需量及发生时间",
      category: :demand,
      scaler: -4,
      unit: "kW",
      data_type: :array,
      rdwr: :ro
    },
    # 变量类 (Class 3/4/5)
    %Info{
      oad: <<0x20, 0x00, 0x02, 0x00>>,
      oi: <<0x20, 0x00>>,
      name: "三相电压",
      category: :variable,
      scaler: -1,
      unit: "V",
      data_type: :array,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x00, 0x02, 0x01>>,
      oi: <<0x20, 0x00>>,
      name: "A相电压",
      category: :variable,
      scaler: -1,
      unit: "V",
      data_type: :long_unsigned,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x00, 0x02, 0x02>>,
      oi: <<0x20, 0x00>>,
      name: "B相电压",
      category: :variable,
      scaler: -1,
      unit: "V",
      data_type: :long_unsigned,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x00, 0x02, 0x03>>,
      oi: <<0x20, 0x00>>,
      name: "C相电压",
      category: :variable,
      scaler: -1,
      unit: "V",
      data_type: :long_unsigned,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x01, 0x02, 0x00>>,
      oi: <<0x20, 0x01>>,
      name: "三相电流",
      category: :variable,
      scaler: -3,
      unit: "A",
      data_type: :array,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x01, 0x02, 0x01>>,
      oi: <<0x20, 0x01>>,
      name: "A相电流",
      category: :variable,
      scaler: -3,
      unit: "A",
      data_type: :double_long,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x01, 0x02, 0x02>>,
      oi: <<0x20, 0x01>>,
      name: "B相电流",
      category: :variable,
      scaler: -3,
      unit: "A",
      data_type: :double_long,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x01, 0x02, 0x03>>,
      oi: <<0x20, 0x01>>,
      name: "C相电流",
      category: :variable,
      scaler: -3,
      unit: "A",
      data_type: :double_long,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x02, 0x02, 0x00>>,
      oi: <<0x20, 0x02>>,
      name: "电压相角",
      category: :variable,
      scaler: -1,
      unit: "°",
      data_type: :array,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x03, 0x02, 0x00>>,
      oi: <<0x20, 0x03>>,
      name: "电压电流相角",
      category: :variable,
      scaler: -1,
      unit: "°",
      data_type: :array,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x04, 0x02, 0x00>>,
      oi: <<0x20, 0x04>>,
      name: "有功功率",
      category: :variable,
      scaler: -1,
      unit: "W",
      data_type: :array,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x05, 0x02, 0x00>>,
      oi: <<0x20, 0x05>>,
      name: "无功功率",
      category: :variable,
      scaler: -1,
      unit: "var",
      data_type: :array,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x06, 0x02, 0x00>>,
      oi: <<0x20, 0x06>>,
      name: "视在功率",
      category: :variable,
      scaler: -1,
      unit: "VA",
      data_type: :array,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x0A, 0x02, 0x00>>,
      oi: <<0x20, 0x0A>>,
      name: "功率因数",
      category: :variable,
      scaler: -3,
      unit: nil,
      data_type: :array,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x0F, 0x02, 0x00>>,
      oi: <<0x20, 0x0F>>,
      name: "电网频率",
      category: :variable,
      scaler: -2,
      unit: "Hz",
      data_type: :long_unsigned,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x10, 0x02, 0x00>>,
      oi: <<0x20, 0x10>>,
      name: "表内温度",
      category: :variable,
      scaler: -1,
      unit: "℃",
      data_type: :long,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x11, 0x02, 0x00>>,
      oi: <<0x20, 0x11>>,
      name: "时钟电池电压",
      category: :variable,
      scaler: -2,
      unit: "V",
      data_type: :long_unsigned,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x14, 0x02, 0x00>>,
      oi: <<0x20, 0x14>>,
      name: "电能表运行状态字",
      category: :status,
      scaler: 0,
      unit: nil,
      data_type: :array,
      rdwr: :ro
    },
    %Info{
      oad: <<0x20, 0x21, 0x02, 0x00>>,
      oi: <<0x20, 0x21>>,
      name: "数据冻结时间",
      category: :time,
      scaler: 0,
      unit: nil,
      data_type: :date_time_s,
      rdwr: :ro
    },
    # 参变量类 (Class 8)
    %Info{
      oad: <<0x40, 0x00, 0x02, 0x00>>,
      oi: <<0x40, 0x00>>,
      name: "日期时间",
      category: :parameter,
      scaler: 0,
      unit: nil,
      data_type: :date_time_s,
      rdwr: :rw
    },
    %Info{
      oad: <<0x40, 0x01, 0x02, 0x00>>,
      oi: <<0x40, 0x01>>,
      name: "通信地址",
      category: :parameter,
      scaler: 0,
      unit: nil,
      data_type: :octet_string,
      rdwr: :rw
    },
    %Info{
      oad: <<0x40, 0x02, 0x02, 0x00>>,
      oi: <<0x40, 0x02>>,
      name: "表号",
      category: :parameter,
      scaler: 0,
      unit: nil,
      data_type: :octet_string,
      rdwr: :rw
    },
    %Info{
      oad: <<0x40, 0x03, 0x02, 0x00>>,
      oi: <<0x40, 0x03>>,
      name: "客户编号",
      category: :parameter,
      scaler: 0,
      unit: nil,
      data_type: :octet_string,
      rdwr: :rw
    },
    %Info{
      oad: <<0x40, 0x04, 0x02, 0x00>>,
      oi: <<0x40, 0x04>>,
      name: "设备地理位置",
      category: :parameter,
      scaler: 0,
      unit: nil,
      data_type: :structure,
      rdwr: :rw
    },
    %Info{
      oad: <<0x40, 0x05, 0x02, 0x00>>,
      oi: <<0x40, 0x05>>,
      name: "组地址",
      category: :parameter,
      scaler: 0,
      unit: nil,
      data_type: :array,
      rdwr: :rw
    },
    # 冻结类 (Class 9)
    %Info{
      oad: <<0x50, 0x02, 0x02, 0x00>>,
      oi: <<0x50, 0x02>>,
      name: "分钟冻结",
      category: :freeze,
      scaler: 0,
      unit: nil,
      data_type: :record,
      rdwr: :ro
    },
    %Info{
      oad: <<0x50, 0x03, 0x02, 0x00>>,
      oi: <<0x50, 0x03>>,
      name: "小时冻结",
      category: :freeze,
      scaler: 0,
      unit: nil,
      data_type: :record,
      rdwr: :ro
    },
    %Info{
      oad: <<0x50, 0x04, 0x02, 0x00>>,
      oi: <<0x50, 0x04>>,
      name: "日冻结",
      category: :freeze,
      scaler: 0,
      unit: nil,
      data_type: :record,
      rdwr: :ro
    },
    %Info{
      oad: <<0x50, 0x06, 0x02, 0x00>>,
      oi: <<0x50, 0x06>>,
      name: "月冻结",
      category: :freeze,
      scaler: 0,
      unit: nil,
      data_type: :record,
      rdwr: :ro
    },
    # 采集监控类
    %Info{
      oad: <<0x60, 0x12, 0x03, 0x00>>,
      oi: <<0x60, 0x12>>,
      name: "采集任务数据",
      category: :collection,
      scaler: 0,
      unit: nil,
      data_type: :record,
      rdwr: :ro
    },
    # 端口类
    %Info{
      oad: <<0xF2, 0x01, 0x02, 0x01>>,
      oi: <<0xF2, 0x01>>,
      name: "RS485端口1",
      category: :port,
      scaler: 0,
      unit: nil,
      data_type: :structure,
      rdwr: :rw
    }
  ]

  @by_oad Map.new(@catalog, &{&1.oad, &1})

  @doc "Returns all built-in standard OAD metadata entries."
  @spec all() :: [Info.t()]
  def all, do: @catalog

  @doc """
  Looks up metadata for an OAD (4-byte binary, 32-bit integer, or hex string like `"20000200"`).
  """
  @spec lookup(binary() | non_neg_integer() | String.t()) ::
          {:ok, Info.t()} | {:error, :unknown_oad}
  def lookup(input) do
    with {:ok, oad} <- normalize_oad(input),
         {:ok, info} <- Map.fetch(@by_oad, oad) do
      {:ok, info}
    else
      _ -> {:error, :unknown_oad}
    end
  end

  @doc "Searches built-in OAD entries by Chinese/English keyword, category, unit, or hex prefix."
  @spec search(String.t()) :: [Info.t()]
  def search(keyword) when is_binary(keyword) do
    q = String.downcase(keyword)

    Enum.filter(@catalog, fn info ->
      hex = Base.encode16(info.oad, case: :lower)

      String.contains?(String.downcase(info.name), q) or
        String.contains?(Atom.to_string(info.category), q) or
        String.contains?(String.downcase(info.unit || ""), q) or
        String.contains?(hex, q)
    end)
  end

  defguardp is_hex_char(c) when c in ?0..?9 or c in ?A..?F or c in ?a..?f

  @doc """
  Normalizes a 4-byte OAD from binary, 32-bit integer, or hex string (with optional `0x` prefix).
  """
  @spec normalize_oad(binary() | non_neg_integer() | String.t()) ::
          {:ok, <<_::32>>} | {:error, :invalid_oad}
  def normalize_oad(<<a, b, c, d>> = str)
      when is_hex_char(a) and is_hex_char(b) and is_hex_char(c) and is_hex_char(d) do
    {:ok, oi} = Base.decode16(String.upcase(str))
    {:ok, <<oi::binary, 0x02, 0x00>>}
  end

  def normalize_oad(<<_::32>> = oad), do: {:ok, oad}

  def normalize_oad(int) when is_integer(int) and int in 0..0xFFFFFFFF,
    do: {:ok, <<int::32>>}

  def normalize_oad(str) when is_binary(str) do
    clean =
      str
      |> String.trim()
      |> String.replace_prefix("0x", "")
      |> String.replace_prefix("0X", "")
      |> String.replace(~r/[\s_:-]+/, "")
      |> String.upcase()

    case Base.decode16(clean) do
      {:ok, <<_::32>> = oad} -> {:ok, oad}
      {:ok, <<oi::binary-size(2)>>} -> {:ok, <<oi::binary, 0x02, 0x00>>}
      _ -> {:error, :invalid_oad}
    end
  end

  def normalize_oad(_), do: {:error, :invalid_oad}

  @doc """
  Converts a raw numeric A-XDR value using a power-of-10 `scaler` (from `Scaler_Unit`
  or `ObjectId.Info`) and optional transformer ratios (`:ct`, `:pt`, `:multiplier`).
  """
  @spec scale(number() | {atom(), number()}, integer(), keyword()) :: float()
  def scale(raw, scaler, opts \\ [])

  def scale({_type, number}, scaler, opts) when is_number(number),
    do: scale(number, scaler, opts)

  def scale(number, scaler, opts)
      when is_number(number) and is_integer(scaler) and is_list(opts) do
    factor =
      case Keyword.get(opts, :multiplier) do
        nil -> Keyword.get(opts, :ct, 1) * Keyword.get(opts, :pt, 1)
        mult -> mult
      end

    number * :math.pow(10, scaler) * factor
  end
end
