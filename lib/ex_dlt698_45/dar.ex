defmodule ExDlt69845.DAR do
  @moduledoc """
  DL/T 698.45 Data Access Result (DAR) code names and helpers.
  """

  @names %{
    0 => :ok,
    1 => :hardware_failure,
    2 => :temporary_failure,
    3 => :read_write_denied,
    4 => :object_undefined,
    5 => :interface_class_mismatch,
    6 => :object_not_existent,
    7 => :type_mismatch,
    8 => :out_of_bounds,
    9 => :data_block_unavailable,
    10 => :segmented_transfer_cancelled,
    11 => :not_in_segmented_transfer,
    12 => :block_write_cancelled,
    13 => :not_in_block_write,
    14 => :invalid_data_block_number,
    15 => :invalid_password_or_unauthorized,
    16 => :baud_rate_unchangeable,
    17 => :yearly_time_zone_overflow,
    18 => :daily_time_slot_overflow,
    19 => :tariff_count_overflow,
    20 => :security_authentication_mismatch,
    21 => :duplicate_recharge,
    22 => :esam_verification_failure,
    23 => :security_authentication_failure,
    24 => :customer_id_mismatch,
    25 => :recharge_count_error,
    26 => :hoarding_limit_exceeded,
    27 => :invalid_address,
    28 => :symmetric_decryption_error,
    29 => :asymmetric_decryption_error,
    30 => :signature_error,
    31 => :meter_suspended,
    32 => :invalid_time_tag,
    33 => :request_timeout,
    34 => :esam_p1p2_incorrect,
    35 => :esam_lc_incorrect,
    255 => :other
  }

  @doc "Returns true when the DAR code indicates success (0)."
  @spec ok?(byte()) :: boolean()
  def ok?(0), do: true
  def ok?(code) when code in 1..255, do: false

  @doc "Maps a DAR byte to its symbolic name, or `:unknown` for reserved codes."
  @spec name(byte()) :: atom()
  def name(code) when code in 0..255, do: Map.get(@names, code, :unknown)
end
