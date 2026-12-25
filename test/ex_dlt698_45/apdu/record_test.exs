defmodule ExDlt69845.APDU.RecordTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.APDU.{Data, Get}

  test "encodes and decodes RSD, CSD, MS, SID, SID_MAC, COMDCB, and RCSD Data values" do
    ts1 = Base.decode16!("07E00114000000")
    ts2 = Base.decode16!("07E00115000000")
    oad1 = Base.decode16!("20210200")
    oad2 = Base.decode16!("00100200")

    values = [
      {:csd, {:oad, oad1}},
      {:csd, {:road, {oad1, [oad2]}}},
      {:rcsd, [{:oad, oad1}, {:road, {oad1, [oad2]}}]},
      {:sid, {0x01020304, <<0xAA, 0xBB>>}},
      {:sid_mac, {{0x01020304, <<0xAA>>}, <<1, 2, 3, 4>>}},
      {:comdcb, {6, 2, 8, 1, 0}},
      {:ms, :none},
      {:ms, :all},
      {:ms, {:user_types, [1, 2, 3]}},
      {:ms, {:addresses, [<<0x05, 0x01, 0x02>>, <<0x05, 0x03, 0x04>>]}},
      {:ms, {:config_indices, [1, 256]}},
      {:ms, {:user_type_regions, [{1, {:unsigned, 1}, {:unsigned, 5}}]}},
      {:ms, {:address_regions, [{0, {:tsa, <<0x05, 1>>}, {:tsa, <<0x05, 9>>}}]}},
      {:ms, {:config_index_regions, [{3, {:long_unsigned, 1}, {:long_unsigned, 10}}]}},
      {:ms, {:device_types, [100, 200]}},
      {:ms, {:logical_device, 2}},
      {:rsd, :none},
      {:rsd, {:selector1, oad1, {:date_time_s, ts1}}},
      {:rsd, {:selector2, oad1, {:date_time_s, ts1}, {:date_time_s, ts2}, {:ti, {3, 1}}}},
      {:rsd, {:selector3, [{oad1, {:date_time_s, ts1}, {:date_time_s, ts2}, nil}]}},
      {:rsd, {:selector4, ts1, :all}},
      {:rsd, {:selector5, ts1, {:user_types, [1]}}},
      {:rsd, {:selector6, ts1, ts2, {2, 15}, :all}},
      {:rsd, {:selector7, ts1, ts2, {3, 1}, :none}},
      {:rsd, {:selector8, ts1, ts2, {1, 5}, {:config_indices, [1]}}},
      {:rsd, {:selector9, 3}},
      {:rsd, {:selector10, 5, :all}},
      {:rsd, {:selector11, [{:selector9, 1}, {:selector1, oad1, {:unsigned, 7}}]}}
    ]

    for value <- values do
      assert {:ok, wire} = Data.encode(value)
      assert {:ok, ^value, <<>>} = Data.decode(wire)
    end
  end

  test "GetRequestRecord and GetResponseRecord match Annex D.3.3(1) vectors" do
    req_wire =
      Base.decode16!("0503035004020001202102001C07E00114000000020020210200000010020000")

    oad = Base.decode16!("50040200")
    ts = Base.decode16!("07E00114000000")
    rsd = {:selector1, Base.decode16!("20210200"), {:date_time_s, ts}}
    rcsd = [{:oad, Base.decode16!("20210200")}, {:oad, Base.decode16!("00100200")}]

    assert Get.encode_record_request(3, oad, rsd, rcsd) == {:ok, req_wire}

    resp_wire =
      Base.decode16!(
        "85030350040200020020210200000010020001011C07E001140000000105060000000006000000000600000000060000000006000000000000"
      )

    expected_energy = {:array, List.duplicate({:double_long_unsigned, 0}, 5)}

    assert Get.record_response(resp_wire, 3, oad) ==
             {:ok,
              {:record,
               %{
                 oad: oad,
                 rcsd: rcsd,
                 result: {:rows, [[{:date_time_s, ts}, expected_energy]]}
               }}, %{follow_report: nil, time_tag: nil}}
  end

  test "GetRequestRecord with Selector5, MS addresses, and ROAD matches Annex D.3.3(2) vector" do
    req_wire =
      Base.decode16!(
        "050304601203000507E0011400000003050604000000012106040000000122060400000001230604000000012406040000000125050040010200006040020000604102000060420200015004020002001002000020020000"
      )

    oad = Base.decode16!("60120300")
    ts = Base.decode16!("07E00114000000")

    tsas =
      for last <- 0x21..0x25 do
        <<0x04, 0x00, 0x00, 0x00, 0x01, last>>
      end

    rsd = {:selector5, ts, {:addresses, tsas}}

    rcsd = [
      {:oad, Base.decode16!("40010200")},
      {:oad, Base.decode16!("60400200")},
      {:oad, Base.decode16!("60410200")},
      {:oad, Base.decode16!("60420200")},
      {:road,
       {Base.decode16!("50040200"), [Base.decode16!("00100200"), Base.decode16!("00200200")]}}
    ]

    assert Get.encode_record_request(4, oad, rsd, rcsd) == {:ok, req_wire}
  end

  test "encodes and decodes GetRequestRecordList, GetRequestNext, and GetRequestMD5" do
    oad = Base.decode16!("50040200")
    col = Base.decode16!("20210200")

    assert {:ok, list_req} =
             Get.encode_record_list_request(1, [{oad, {:selector9, 1}, [{:oad, col}]}])

    assert <<5, 4, 1, 1, ^oad::binary, 9, 1, 1, 0, ^col::binary, 0>> = list_req

    list_resp = <<0x85, 4, 1, 1, oad::binary, 1, 0, col::binary, 0, 3, 0, 0>>

    assert Get.record_list_response(list_resp, 1, [oad]) ==
             {:ok, {:record_list, [%{oad: oad, rcsd: [{:oad, col}], result: {:dar, 3}}]},
              %{follow_report: nil, time_tag: nil}}

    assert Get.encode_next_request(2, 1) == {:ok, <<5, 5, 2, 0, 1, 0>>}

    next_dar = <<0x85, 5, 2, 1, 0, 1, 0, 9, 0, 0>>

    assert Get.next_response(next_dar, 2) ==
             {:ok, {:next, %{last?: true, block: 1, result: {:dar, 9}}},
              %{follow_report: nil, time_tag: nil}}

    next_normals = <<0x85, 5, 2, 0, 0, 1, 1, 1, col::binary, 1, 17, 42, 0, 0>>

    assert Get.next_response(next_normals, 2) ==
             {:ok,
              {:next,
               %{last?: false, block: 1, result: {:normals, [{col, {:data, {:unsigned, 42}}}]}}},
              %{follow_report: nil, time_tag: nil}}

    next_records =
      <<0x85, 5, 2, 1, 0, 2, 2, 1, oad::binary, 1, 0, col::binary, 1, 1, 17, 7, 0, 0>>

    assert Get.next_response(next_records, 2) ==
             {:ok,
              {:next,
               %{
                 last?: true,
                 block: 2,
                 result:
                   {:records,
                    [%{oad: oad, rcsd: [{:oad, col}], result: {:rows, [[{:unsigned, 7}]]}}]}
               }}, %{follow_report: nil, time_tag: nil}}

    assert Get.encode_md5_request(3, oad) == {:ok, <<5, 6, 3, oad::binary, 0>>}
    digest = :binary.copy(<<0xAB>>, 16)

    assert Get.md5_response(<<0x85, 6, 3, oad::binary, 1, 16, digest::binary, 0, 0>>, 3, oad) ==
             {:ok, {:md5, digest}, %{follow_report: nil, time_tag: nil}}

    assert Get.md5_response(<<0x85, 6, 3, oad::binary, 0, 4, 0, 0>>, 3, oad) ==
             {:ok, {:dar, 4}, %{follow_report: nil, time_tag: nil}}
  end
end
