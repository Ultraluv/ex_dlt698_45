defmodule ExDlt69845.ProtocolExtensionsTest do
  use ExUnit.Case, async: true
  import ExUnit.CaptureIO

  alias ExDlt69845.APDU.{Compact, Data, Get, Proxy}
  alias ExDlt69845.Codec.JSON
  alias ExDlt69845.{Frame, PubSub, Query}
  alias ExDlt69845.Frame.Address

  @oad1 <<0x20, 0x0F, 0x02, 0x00>>
  @oad2 <<0x20, 0x00, 0x02, 0x01>>
  @omd1 <<0x00, 0x10, 0x01, 0x00>>
  @rec_oad <<0x50, 0x04, 0x02, 0x00>>
  @tsa <<0x05, 1, 2, 3, 4, 5>>
  @addr %Address{server: <<0x12, 0x34, 0x56, 0x78, 0x90, 0x12>>}

  test "APDU.Data converts date_time_s and date_time to and from NaiveDateTime" do
    # 2026-12-27 is Sunday -> DL/T 698.45 Table 30 day_of_week = 0
    sunday = ~N[2026-12-27 08:30:45.123456]
    monday = ~N[2026-12-28 14:05:09.007000]

    assert {:date_time_s, <<2026::16, 12, 27, 8, 30, 45>>} =
             dts = Data.naive_datetime_to_date_time_s(sunday)

    assert {:ok, ~N[2026-12-27 08:30:45]} = Data.date_time_s_to_naive_datetime(dts)
    assert {:ok, ~N[2026-12-27 08:30:45]} = Data.date_time_s_to_naive_datetime(elem(dts, 1))

    assert {:date_time, <<2026::16, 12, 27, 0, 8, 30, 45, 123::16>>} =
             dt_sun = Data.naive_datetime_to_date_time(sunday)

    assert {:date_time, <<2026::16, 12, 28, 1, 14, 5, 9, 7::16>>} =
             dt_mon = Data.naive_datetime_to_date_time(monday)

    assert {:ok, ~N[2026-12-27 08:30:45.123]} = Data.date_time_to_naive_datetime(dt_sun)
    assert {:ok, ~N[2026-12-28 14:05:09.007]} = Data.date_time_to_naive_datetime(elem(dt_mon, 1))

    # Wildcard and invalid calendar dates / lengths
    assert {:error, :invalid_date_time} =
             Data.date_time_s_to_naive_datetime(<<0xFFFF::16, 1, 1, 0, 0, 0>>)

    assert {:error, :invalid_date_time} =
             Data.date_time_s_to_naive_datetime(<<2026::16, 13, 1, 0, 0, 0>>)

    assert {:error, :invalid_date_time} = Data.date_time_s_to_naive_datetime(<<1, 2>>)

    assert {:error, :invalid_date_time} =
             Data.date_time_to_naive_datetime(<<2026::16, 2, 30, 1, 0, 0, 0, 0::16>>)

    assert {:error, :invalid_date_time} =
             Data.date_time_to_naive_datetime(<<2026::16, 1, 1, 1, 0, 0, 0, 1000::16>>)

    assert {:error, :invalid_date_time} = Data.date_time_to_naive_datetime(<<1, 2>>)

    # Get.request/2 and encode_request / encode_list_request with optional TimeTag
    assert <<5, 2, 1, 1, @oad1::binary, 0>> = Get.request(1, [@oad1])
    tt = %{sent_at: <<2026::16, 12, 25, 14, 0, 0>>, delay: {1, 10}}
    assert {:ok, <<5, 1, 2, @oad1::binary, 0>>} = Get.encode_request(2, @oad1)
    assert {:ok, <<5, 1, 2, @oad1::binary, 1, _::binary>>} = Get.encode_request(2, @oad1, tt)
    assert {:error, :invalid_get_request} = Get.encode_request(99, @oad1)
    assert {:ok, <<5, 2, 2, 1, @oad1::binary, 0>>} = Get.encode_list_request(2, [@oad1])

    assert {:ok, <<5, 2, 2, 1, @oad1::binary, 1, _::binary>>} =
             Get.encode_list_request(2, [@oad1], tt)

    assert {:error, :invalid_get_request} = Get.encode_list_request(2, [<<1>>])
    assert {:error, :invalid_get_request} = Get.encode_list_request(2, [])
  end

  test "APDU.Proxy covers all 8 sub-services (0x09 0x01-0x08 / 0x89 0x01-0x08)" do
    # [1] ProxyGetRequestList error paths
    assert {:error, :invalid_proxy_request} =
             Proxy.encode_get_list_request(1, 10, [%{tsa: @tsa, timeout: 5, oads: [<<1>>]}])

    assert {:error, :invalid_proxy_request} =
             Proxy.encode_get_list_request(1, 10, [%{tsa: @tsa, timeout: 5, oads: []}])

    assert {:error, :invalid_proxy_request} = Proxy.encode_get_list_request(1, 10, [:bad])

    # [2] ProxyGetRequestRecord
    assert {:ok, <<0x09, 2, 1, 10::16, 6, @tsa::binary, @rec_oad::binary, _::binary>>} =
             Proxy.encode_get_record_request(1, 10, @tsa, @rec_oad, {:selector9, 1}, [
               {:oad, @oad1}
             ])

    assert {:error, :invalid_proxy_request} =
             Proxy.encode_get_record_request(1, 10, @tsa, @rec_oad, :bad_rsd, [])

    assert {:error, :invalid_proxy_request} =
             Proxy.encode_get_record_request(99, 10, @tsa, @rec_oad, :none, [])

    rec_resp = <<0x89, 2, 1, 6, @tsa::binary, @rec_oad::binary, 1, 0, @oad1::binary, 0, 4, 0, 0>>

    assert {:ok, {:proxy_get_record, {@tsa, %{oad: @rec_oad, result: {:dar, 4}}}}, _} =
             Proxy.get_record_response(rec_resp, 1)

    assert {:error, :invalid_proxy_response} = Proxy.get_record_response(<<0x89, 2, 1, 1, 0>>, 1)
    assert {:ok, {:remote_error, 2}, _} = Proxy.get_record_response(<<0xEE, 1, 2, 0, 0>>, 1)

    # [3] ProxySetRequestList
    assert {:ok, <<0x09, 3, 1, 10::16, 1, 6, @tsa::binary, 5::16, 1, @oad1::binary, 17, 7, 0>>} =
             Proxy.encode_set_list_request(1, 10, [
               %{tsa: @tsa, timeout: 5, items: [{@oad1, {:unsigned, 7}}]}
             ])

    assert {:error, :invalid_proxy_request} = Proxy.encode_set_list_request(1, 10, [])

    assert {:error, :invalid_proxy_request} =
             Proxy.encode_set_list_request(1, 10, [%{tsa: @tsa, timeout: 5, items: []}])

    assert {:error, :invalid_proxy_request} =
             Proxy.encode_set_list_request(1, 10, [%{tsa: @tsa, timeout: 5, items: [:bad]}])

    assert {:error, :invalid_proxy_request} =
             Proxy.encode_set_list_request(1, 10, [
               %{tsa: @tsa, timeout: 5, items: [{@oad1, {:bad, 1}}]}
             ])

    assert {:error, :invalid_proxy_request} = Proxy.encode_set_list_request(1, 10, [:bad])

    set_resp = <<0x89, 3, 1, 1, 6, @tsa::binary, 1, @oad1::binary, 0, 0, 0>>

    assert {:ok, {:proxy_set_list, [{@tsa, [{@oad1, {:dar, 0}}]}]}, _} =
             Proxy.set_list_response(set_resp, 1)

    assert {:error, :invalid_proxy_response} =
             Proxy.set_list_response(<<0x89, 3, 1, 1, 6, @tsa::binary, 1, 1, 2>>, 1)

    assert {:ok, {:remote_error, 2}, _} = Proxy.set_list_response(<<0xEE, 1, 2, 0, 0>>, 1)

    # [4] ProxySetThenGetRequestList
    assert {:ok, <<0x09, 4, 1, 10::16, _::binary>>} =
             Proxy.encode_set_then_get_list_request(1, 10, [
               %{tsa: @tsa, timeout: 5, items: [{@oad1, {:unsigned, 1}, @oad2, 2}]}
             ])

    assert {:error, :invalid_proxy_request} = Proxy.encode_set_then_get_list_request(1, 10, [])

    assert {:error, :invalid_proxy_request} =
             Proxy.encode_set_then_get_list_request(1, 10, [%{tsa: @tsa, timeout: 5, items: []}])

    assert {:error, :invalid_proxy_request} =
             Proxy.encode_set_then_get_list_request(1, 10, [
               %{tsa: @tsa, timeout: 5, items: [:bad]}
             ])

    assert {:error, :invalid_proxy_request} =
             Proxy.encode_set_then_get_list_request(1, 10, [
               %{tsa: @tsa, timeout: 5, items: [{@oad1, {:bad, 1}, @oad2, 0}]}
             ])

    stg_resp =
      <<0x89, 4, 1, 1, 6, @tsa::binary, 1, @oad1::binary, 0, @oad2::binary, 1, 17, 9, 0, 0>>

    expected_stg = [{@tsa, [{@oad1, {:dar, 0}, @oad2, {:data, {:unsigned, 9}}}]}]

    assert {:ok, {:proxy_set_then_get_list, ^expected_stg}, _} =
             Proxy.set_then_get_list_response(stg_resp, 1)

    assert {:error, :invalid_proxy_response} =
             Proxy.set_then_get_list_response(<<0x89, 4, 1, 1, 6, @tsa::binary, 1, 1>>, 1)

    assert {:ok, {:remote_error, 2}, _} =
             Proxy.set_then_get_list_response(<<0xEE, 1, 2, 0, 0>>, 1)

    # [5] ProxyActionRequestList
    assert {:ok, <<0x09, 5, 1, 10::16, _::binary>>} =
             Proxy.encode_action_list_request(1, 10, [
               %{tsa: @tsa, timeout: 5, items: [{@omd1, nil}]}
             ])

    assert {:error, :invalid_proxy_request} = Proxy.encode_action_list_request(1, 10, [])

    act_resp =
      <<0x89, 5, 1, 1, 6, @tsa::binary, 2, @omd1::binary, 0, 0, @omd1::binary, 0, 1, 17, 5, 0, 0>>

    assert {:ok,
            {:proxy_action_list,
             [
               {@tsa,
                [{@omd1, {:action, 0, nil}}, {@omd1, {:action, 0, {:data, {:unsigned, 5}}}}]}
             ]}, _} = Proxy.action_list_response(act_resp, 1)

    assert {:error, :invalid_proxy_response} =
             Proxy.action_list_response(
               <<0x89, 5, 1, 1, 6, @tsa::binary, 1, @omd1::binary, 0, 9>>,
               1
             )

    assert {:error, :invalid_proxy_response} =
             Proxy.action_list_response(
               <<0x89, 5, 1, 1, 6, @tsa::binary, 1, @omd1::binary, 0, 1, 99>>,
               1
             )

    assert {:error, :invalid_proxy_response} =
             Proxy.action_list_response(<<0x89, 5, 1, 1, 6, @tsa::binary, 1, 1>>, 1)

    assert {:ok, {:remote_error, 2}, _} = Proxy.action_list_response(<<0xEE, 1, 2, 0, 0>>, 1)

    # [6] ProxyActionThenGetRequestList
    assert {:ok, <<0x09, 6, 1, 10::16, _::binary>>} =
             Proxy.encode_action_then_get_list_request(1, 10, [
               %{tsa: @tsa, timeout: 5, items: [{@omd1, nil, @oad1, 1}]}
             ])

    assert {:error, :invalid_proxy_request} = Proxy.encode_action_then_get_list_request(1, 10, [])

    atg_resp =
      <<0x89, 6, 1, 1, 6, @tsa::binary, 1, @omd1::binary, 0, 0, @oad1::binary, 1, 17, 6, 0, 0>>

    expected_atg = [{@tsa, [{@omd1, {:action, 0, nil}, @oad1, {:data, {:unsigned, 6}}}]}]

    assert {:ok, {:proxy_action_then_get_list, ^expected_atg}, _} =
             Proxy.action_then_get_list_response(atg_resp, 1)

    assert {:error, :invalid_proxy_response} =
             Proxy.action_then_get_list_response(
               <<0x89, 6, 1, 1, 6, @tsa::binary, 1, @omd1::binary, 0, 0, 1>>,
               1
             )

    assert {:error, :invalid_proxy_response} =
             Proxy.action_then_get_list_response(<<0x89, 6, 1, 1, 6, @tsa::binary, 1, 1>>, 1)

    assert {:ok, {:remote_error, 2}, _} =
             Proxy.action_then_get_list_response(<<0xEE, 1, 2, 0, 0>>, 1)

    # [8] ProxyInnerTransCommandRequest / Response
    assert {:ok, <<0x09, 8, 1, 1, 2, 5::16, 100::16, 2, 0xAA, 0xBB, 0>>} =
             Proxy.encode_inner_trans_command_request(1, [
               %{
                 logical_address: 2,
                 frame_timeout_s: 5,
                 byte_timeout_ms: 100,
                 command: <<0xAA, 0xBB>>
               }
             ])

    assert {:error, :invalid_proxy_request} = Proxy.encode_inner_trans_command_request(1, [])
    assert {:error, :invalid_proxy_request} = Proxy.encode_inner_trans_command_request(1, [:bad])

    inner_resp = <<0x89, 8, 1, 2, 1, 0, 4, 2, 1, 2, 0xDE, 0xAD, 0, 0>>

    assert {:ok, {:proxy_inner_trans, [{1, {:dar, 4}}, {2, {:trans_data, <<0xDE, 0xAD>>}}]}, _} =
             Proxy.inner_trans_command_response(inner_resp, 1)

    assert {:error, :invalid_proxy_response} =
             Proxy.inner_trans_command_response(<<0x89, 8, 1, 1>>, 1)

    assert {:error, :invalid_proxy_response} =
             Proxy.inner_trans_command_response(<<0x89, 8, 1, 1, 1, 9>>, 1)

    assert {:ok, {:remote_error, 2}, _} =
             Proxy.inner_trans_command_response(<<0xEE, 1, 2, 0, 0>>, 1)
  end

  test "APDU.Compact covers COMPACT-GET, COMPACT-SET, and COMPACT-PROXY (0x45/0x46/0x49)" do
    # COMPACT-GET [1..3]
    assert {:ok, <<0x45, 1, 1, @oad1::binary, 0>>} = Compact.encode_get_request(1, @oad1)

    assert {:ok, <<0x45, 2, 1, 1, @oad1::binary, 0>>} =
             Compact.encode_get_list_request(1, [@oad1])

    assert {:ok, <<0x45, 3, 1, @rec_oad::binary, _::binary>>} =
             Compact.encode_get_record_request(1, @rec_oad, {:selector9, 1}, [{:oad, @oad1}])

    assert {:ok, {:data, {:unsigned, 7}}, _} =
             Compact.get_response(<<0xC5, 1, 1, 1, 17, 7, 0, 0>>, 1)

    assert {:ok, {:remote_error, 2}, _} = Compact.get_response(<<0xEE, 1, 2, 0, 0>>, 1)

    assert {:ok, {:compact_list, [{:data, {:unsigned, 7}}, {:dar, 4}]}, _} =
             Compact.get_list_response(<<0xC5, 2, 1, 2, 1, 17, 7, 0, 4, 0, 0>>, 1)

    assert {:error, :invalid_compact_response} = Compact.get_list_response(<<0xC5, 2, 1>>, 1)
    assert {:ok, {:remote_error, 2}, _} = Compact.get_list_response(<<0xEE, 1, 2, 0, 0>>, 1)

    assert {:ok, {:compact_record, {:rows, [[{:unsigned, 1}, {:unsigned, 2}]]}}, _} =
             Compact.get_record_response(<<0xC5, 3, 1, 1, 1, 17, 1, 17, 2, 0, 0>>, 1, 2)

    assert {:ok, {:compact_record, {:dar, 4}}, _} =
             Compact.get_record_response(<<0xC5, 3, 1, 0, 4, 0, 0>>, 1, 2)

    assert {:error, :invalid_compact_response} =
             Compact.get_record_response(<<0xC5, 3, 1, 1, 1, 99>>, 1, 1)

    assert {:error, :invalid_compact_response} =
             Compact.get_record_response(<<0xC5, 3, 1, 9>>, 1, 1)

    assert {:ok, {:remote_error, 2}, _} = Compact.get_record_response(<<0xEE, 1, 2, 0, 0>>, 1, 1)

    # COMPACT-SET [1..2]
    assert {:ok, <<0x46, 1, 1, @oad1::binary, 17, 5, 0>>} =
             Compact.encode_set_request(1, @oad1, {:unsigned, 5})

    assert {:ok, <<0x46, 2, 1, 1, @oad1::binary, 17, 5, 0>>} =
             Compact.encode_set_list_request(1, [{@oad1, {:unsigned, 5}}])

    assert {:ok, {:dar, 0}, _} = Compact.set_response(<<0xC6, 1, 1, 0, 0, 0>>, 1)
    assert {:ok, {:remote_error, 2}, _} = Compact.set_response(<<0xEE, 1, 2, 0, 0>>, 1)

    assert {:ok, {:compact_set_list, [{:dar, 0}, {:dar, 3}]}, _} =
             Compact.set_list_response(<<0xC6, 2, 1, 2, 0, 3, 0, 0>>, 1)

    assert {:error, :invalid_compact_response} =
             Compact.set_list_response(<<0xC6, 2, 1, 5, 0>>, 1)

    assert {:ok, {:remote_error, 2}, _} = Compact.set_list_response(<<0xEE, 1, 2, 0, 0>>, 1)

    # COMPACT-PROXY [1..6]
    assert {:ok, <<0x49, 1, 1, 10::16, 6, @tsa::binary, 1, @oad1::binary, 0>>} =
             Compact.encode_proxy_get_request(1, 10, @tsa, [@oad1])

    assert {:error, :invalid_compact_request} =
             Compact.encode_proxy_get_request(1, 10, @tsa, [<<1>>])

    assert {:error, :invalid_compact_request} = Compact.encode_proxy_get_request(1, 10, @tsa, [])

    assert {:ok, {:compact_proxy_get, [{:data, {:unsigned, 8}}]}, _} =
             Compact.proxy_get_response(<<0xC9, 1, 1, 1, 1, 17, 8, 0, 0>>, 1)

    assert {:ok, {:remote_error, 2}, _} = Compact.proxy_get_response(<<0xEE, 1, 2, 0, 0>>, 1)

    assert {:ok, <<0x49, 2, 1, 10::16, 6, @tsa::binary, @rec_oad::binary, _::binary>>} =
             Compact.encode_proxy_get_record_request(1, 10, @tsa, @rec_oad, {:selector9, 1}, [
               {:oad, @oad1}
             ])

    assert {:error, :invalid_compact_request} =
             Compact.encode_proxy_get_record_request(1, 10, @tsa, @rec_oad, :bad, [])

    assert {:error, :invalid_compact_request} =
             Compact.encode_proxy_get_record_request(99, 10, @tsa, @rec_oad, :none, [])

    assert {:ok, {:compact_proxy_record, {:dar, 4}}, _} =
             Compact.proxy_get_record_response(<<0xC9, 2, 1, 0, 4, 0, 0>>, 1, 1)

    assert {:ok, {:remote_error, 2}, _} =
             Compact.proxy_get_record_response(<<0xEE, 1, 2, 0, 0>>, 1, 1)

    assert {:ok, <<0x49, 3, 1, _::binary>>} =
             Compact.encode_proxy_set_request(1, 10, @tsa, [{@oad1, {:unsigned, 1}}])

    assert {:error, :invalid_compact_request} = Compact.encode_proxy_set_request(1, 10, @tsa, [])

    assert {:error, :invalid_compact_request} =
             Compact.encode_proxy_set_request(1, 10, @tsa, [:bad])

    assert {:error, :invalid_compact_request} =
             Compact.encode_proxy_set_request(1, 10, @tsa, [{@oad1, {:bad, 1}}])

    assert {:ok, {:compact_proxy_set, [{:dar, 0}]}, _} =
             Compact.proxy_set_response(<<0xC9, 3, 1, 1, 0, 0, 0>>, 1)

    assert {:ok, {:remote_error, 2}, _} = Compact.proxy_set_response(<<0xEE, 1, 2, 0, 0>>, 1)

    assert {:ok, <<0x49, 4, 1, _::binary>>} =
             Compact.encode_proxy_set_then_get_request(1, 10, @tsa, [
               {@oad1, {:unsigned, 1}, @oad2, 0}
             ])

    assert {:error, :invalid_compact_request} =
             Compact.encode_proxy_set_then_get_request(1, 10, @tsa, [:bad])

    assert {:error, :invalid_compact_request} =
             Compact.encode_proxy_set_then_get_request(1, 10, @tsa, [
               {@oad1, {:bad, 1}, @oad2, 0}
             ])

    assert {:ok, {:compact_proxy_set_then_get, [{{:dar, 0}, {:data, {:unsigned, 9}}}]}, _} =
             Compact.proxy_set_then_get_response(<<0xC9, 4, 1, 1, 0, 1, 17, 9, 0, 0>>, 1)

    assert {:error, :invalid_compact_response} =
             Compact.proxy_set_then_get_response(<<0xC9, 4, 1, 1>>, 1)

    assert {:ok, {:remote_error, 2}, _} =
             Compact.proxy_set_then_get_response(<<0xEE, 1, 2, 0, 0>>, 1)

    assert {:ok, <<0x49, 5, 1, _::binary>>} =
             Compact.encode_proxy_action_request(1, 10, @tsa, [{@omd1, nil}])

    assert {:ok,
            {:compact_proxy_action, [{:action, 0, nil}, {:action, 0, {:data, {:unsigned, 3}}}]},
            _} =
             Compact.proxy_action_response(<<0xC9, 5, 1, 2, 0, 0, 0, 1, 17, 3, 0, 0>>, 1)

    assert {:error, :invalid_compact_response} =
             Compact.proxy_action_response(<<0xC9, 5, 1, 1, 0, 9>>, 1)

    assert {:error, :invalid_compact_response} =
             Compact.proxy_action_response(<<0xC9, 5, 1, 1, 0, 1, 99>>, 1)

    assert {:error, :invalid_compact_response} =
             Compact.proxy_action_response(<<0xC9, 5, 1, 1>>, 1)

    assert {:ok, {:remote_error, 2}, _} = Compact.proxy_action_response(<<0xEE, 1, 2, 0, 0>>, 1)

    assert {:ok, <<0x49, 6, 1, _::binary>>} =
             Compact.encode_proxy_action_then_get_request(1, 10, @tsa, [
               {@omd1, nil, @oad1, 0}
             ])

    assert {:ok, {:compact_proxy_action_then_get, [{{:action, 0, nil}, {:dar, 4}}]}, _} =
             Compact.proxy_action_then_get_response(<<0xC9, 6, 1, 1, 0, 0, 0, 4, 0, 0>>, 1)

    assert {:error, :invalid_compact_response} =
             Compact.proxy_action_then_get_response(<<0xC9, 6, 1, 1>>, 1)

    assert {:ok, {:remote_error, 2}, _} =
             Compact.proxy_action_then_get_response(<<0xEE, 1, 2, 0, 0>>, 1)

    # Query.inspect_frame summaries for compact tags
    capture_io(fn ->
      for tag <- [0x45, 0xC5, 0x46, 0xC6, 0x49, 0xC9] do
        {:ok, wire} =
          ExDlt69845.encode_frame(%Frame{
            version: 2017,
            control: 0x43,
            address: @addr,
            payload: <<tag, 1, 1, 0>>
          })

        assert {:ok, _} = Query.inspect_frame(wire)
      end
    end)
  end

  test "Codec.JSON encodes/decodes RFC 8259 JSON and 2026 JSON frames" do
    term = %{
      "null" => nil,
      "bools" => [true, false],
      "ints" => [0, -42, 123_456],
      "floats" => [3.14, -0.5],
      "empty_obj" => %{},
      "empty_arr" => [],
      "escapes" => "a\"b\\c\nd\re\tf\bg\fh\u0001中"
    }

    assert {:ok, json} = JSON.encode(term)
    assert {:ok, ^term} = JSON.decode(json)

    # Atom keys encode cleanly
    assert {:ok, ~s({"k":1})} = JSON.encode(%{k: 1})

    # Scientific notation, whitespace, \/ and \uXXXX escapes
    assert {:ok, [100_000.0, 1.5e-2, "A/B"]} =
             JSON.decode(" [ 1e5 , 1.5E-2 , \"\\u0041\\/B\" ] ")

    # Error cases
    assert {:error, :invalid_json} = JSON.encode(<<0xFF>>)
    assert {:error, :invalid_json} = JSON.encode(%{1 => "bad_key"})
    assert {:error, :invalid_json} = JSON.encode(:atom_val)
    assert {:error, :invalid_json} = JSON.decode("")
    assert {:error, :invalid_json} = JSON.decode("{\"a\":1} trailing")
    assert {:error, :invalid_json} = JSON.decode("\"\\uD800\"")
    assert {:error, :invalid_json} = JSON.decode("\"unterminated")
    assert {:error, :invalid_json} = JSON.decode("[1 2]")
    assert {:error, :invalid_json} = JSON.decode(~s({"a":1 "b":2}))
    assert {:error, :invalid_json} = JSON.decode("{1:2}")
    assert {:error, :invalid_json} = JSON.decode("-abc")
    assert {:error, :invalid_json} = JSON.decode("1e9999")

    # 2026 JSON frame encode/decode (including default 1-arity calls)
    assert {:ok, %Frame{version: 2026, control: 0x44}} = JSON.build_frame(%{"a" => 1})
    assert {:ok, _} = JSON.encode_frame(%{"a" => 1})

    assert {:ok, wire} =
             JSON.encode_frame(%{"oad" => "200F0200", "val" => 50.0},
               address: @addr,
               qos: 0,
               sequence: 3,
               service_type: :notify,
               scramble?: true
             )

    assert {:ok, %Frame{version: 2026, control: 0x4F}, %{"oad" => "200F0200", "val" => 50.0}} =
             JSON.decode_frame(wire)

    # Non-JSON frames return :not_json_frame
    {:ok, axdr_2026} =
      ExDlt69845.encode_frame(%Frame{
        version: 2026,
        control: 0x04,
        management: %Frame.Management{},
        payload: <<1>>
      })

    {:ok, frame_2017} =
      ExDlt69845.encode_frame(%Frame{
        version: 2017,
        control: 0x43,
        address: @addr,
        payload: <<1>>
      })

    assert {:error, :not_json_frame} = JSON.decode_frame(axdr_2026)
    assert {:error, :not_json_frame} = JSON.decode_frame(frame_2017)
    assert {:error, _} = JSON.decode_frame(<<0x68, 0x01>>)
  end

  test "PubSub matches 2026 §6.3.4.3.3 topic wildcards and builds F3 frames" do
    # Exact, +, #, and $ wildcards
    assert PubSub.topic_matches?("meter/a/freq", "meter/a/freq")
    refute PubSub.topic_matches?("meter/a/freq", "meter/b/freq")
    assert PubSub.topic_matches?("meter/+/freq", "meter/001/freq")
    refute PubSub.topic_matches?("meter/+/freq", "meter/001/volt")
    assert PubSub.topic_matches?("meter/a/#", "meter/a")
    assert PubSub.topic_matches?("meter/a/#", "meter/a/b/c")
    assert PubSub.topic_matches?("#", "anything/at/all")
    assert PubSub.topic_matches?("meter/m$/temp", "meter/m1/temp")
    assert PubSub.topic_matches?("meter/m$/temp", "meter/m表/temp")
    refute PubSub.topic_matches?("meter/m$/temp", "meter/m12/temp")
    refute PubSub.topic_matches?("a/b", "a/b/c")
    refute PubSub.topic_matches?("$bad", "xbad")
    refute PubSub.topic_matches?("meter/a", "meter/+")

    assert {:ok, %Frame{control: 0x07, pubsub: {:publish, "m/1"}, payload: <<1, 2>>}} =
             PubSub.publish_frame("m/1", <<1, 2>>)

    assert {:ok, %Frame{control: 0x44, pubsub: {:publish, "m/1"}, payload: ~s({"v":1})}} =
             PubSub.publish_frame("m/1", %{v: 1}, encoding: :json, qos: 1)

    assert {:error, :invalid_pubsub} = PubSub.publish_frame("m/+", <<1>>)
    assert {:error, :invalid_pubsub} = PubSub.publish_frame("m/1", :bad, encoding: :axdr)
    assert {:error, :invalid_json} = PubSub.publish_frame("m/1", :bad_val, encoding: :json)

    assert {:ok, %Frame{control: 0x04, pubsub: {:subscribe, "m/+"}}} =
             PubSub.subscribe_frame("m/+", qos: 2)

    assert {:error, :invalid_pubsub} = PubSub.subscribe_frame("$bad")
  end
end
