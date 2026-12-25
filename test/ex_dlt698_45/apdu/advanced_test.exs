defmodule ExDlt69845.APDU.AdvancedTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.APDU.{Action, Proxy, Report, Security, Set}

  test "REPORT notifications and client confirmations encode and decode cleanly" do
    oad = Base.decode16!("20000200")
    rec_oad = Base.decode16!("50040200")

    list_notif = <<0x88, 1, 0x45, 1, oad::binary, 1, 18, 0x09, 0x6D, 0, 0>>

    assert Report.decode_notification(list_notif) ==
             {:ok, {:list, 5, [{oad, {:data, {:long_unsigned, 2413}}}]},
              %{follow_report: nil, time_tag: nil}}

    assert Report.encode_response_list(5, [oad]) == {:ok, <<0x08, 1, 5, 1, oad::binary, 0>>}

    rec_notif = <<0x88, 2, 2, 1, rec_oad::binary, 1, 0, oad::binary, 1, 1, 17, 10, 0, 0>>

    assert Report.decode_notification(rec_notif) ==
             {:ok,
              {:record_list, 2,
               [%{oad: rec_oad, rcsd: [{:oad, oad}], result: {:rows, [[{:unsigned, 10}]]}}]},
              %{follow_report: nil, time_tag: nil}}

    assert Report.encode_response_record_list(2, [rec_oad]) ==
             {:ok, <<0x08, 2, 2, 1, rec_oad::binary, 0>>}

    trans_notif = <<0x88, 3, 7, oad::binary, 2, 2, 0xAA, 0xBB, 1, 0xCC, 0, 0>>

    assert Report.decode_notification(trans_notif) ==
             {:ok, {:trans_data, 7, oad, [<<0xAA, 0xBB>>, <<0xCC>>]},
              %{follow_report: nil, time_tag: nil}}

    assert Report.encode_response_trans_data(7) == {:ok, <<0x08, 3, 7, 0>>}
  end

  test "SECURITY request and response round-trip all body and auth branches" do
    requests = [
      %{
        body: {:plaintext, <<5, 1, 1, 0, 0, 2, 0, 0>>},
        auth: {:sid_mac, {0x81070001, <<1, 2>>}, <<3, 4, 5, 6>>}
      },
      %{body: {:ciphertext, <<0xDE, 0xAD, 0xBE, 0xEF>>}, auth: {:rn, <<1, 2, 3, 4>>}},
      %{body: {:plaintext, <<1, 2>>}, auth: {:rn_mac, <<1, 2>>, <<3, 4>>}},
      %{body: {:ciphertext, <<9, 8>>}, auth: {:sid, {0x12345678, <<>>}}}
    ]

    for req <- requests do
      assert {:ok, wire} = Security.encode_request(req)
      assert {:ok, ^req} = Security.decode_request(wire)
    end

    responses = [
      %{body: {:plaintext, <<0x85, 1, 1>>}, mac: <<0xAA, 0xBB, 0xCC, 0xDD>>},
      %{body: {:ciphertext, <<1, 2, 3>>}, mac: nil},
      %{body: {:dar, 22}, mac: nil}
    ]

    for resp <- responses do
      assert {:ok, wire} = Security.encode_response(resp)
      assert {:ok, ^resp} = Security.decode_response(wire)
    end
  end

  test "PROXY get list and trans command requests and responses encode and decode" do
    tsa = <<0x05, 0x11, 0x22, 0x33, 0x44, 0x55>>
    oad = Base.decode16!("40010200")
    port_oad = Base.decode16!("F2010201")

    assert {:ok, req} =
             Proxy.encode_get_list_request(1, 30, [%{tsa: tsa, timeout: 5, oads: [oad]}])

    assert <<0x09, 1, 1, 0, 30, 1, 6, ^tsa::binary, 0, 5, 1, ^oad::binary, 0>> = req

    resp = <<0x89, 1, 1, 1, 6, tsa::binary, 1, oad::binary, 1, 17, 99, 0, 0>>

    assert Proxy.get_list_response(resp, 1) ==
             {:ok, {:proxy_get_list, [{tsa, [{oad, {:data, {:unsigned, 99}}}]}]},
              %{follow_report: nil, time_tag: nil}}

    assert {:ok, trans_req} =
             Proxy.encode_trans_command_request(
               2,
               port_oad,
               {6, 2, 8, 1, 0},
               5,
               200,
               <<0x68, 0x16>>
             )

    assert <<0x09, 7, 2, ^port_oad::binary, 6, 2, 8, 1, 0, 0, 5, 0, 200, 2, 0x68, 0x16, 0>> =
             trans_req

    trans_resp = <<0x89, 7, 2, port_oad::binary, 1, 3, 1, 2, 3, 0, 0>>

    assert Proxy.trans_command_response(trans_resp, 2, port_oad) ==
             {:ok, {:trans_data, <<1, 2, 3>>}, %{follow_report: nil, time_tag: nil}}
  end

  test "SET and ACTION ThenGetNormalList encode and decode" do
    oad1 = Base.decode16!("40000200")
    oad2 = Base.decode16!("40010200")
    omd = Base.decode16!("00100100")

    assert {:ok, set_req} = Set.encode_then_get_request(4, [{oad1, {:unsigned, 1}, oad2, 2}])
    assert <<0x06, 3, 4, 1, ^oad1::binary, 17, 1, ^oad2::binary, 2, 0>> = set_req

    set_resp = <<0x86, 3, 4, 1, oad1::binary, 0, oad2::binary, 1, 17, 1, 0, 0>>

    assert Set.then_get_response(set_resp, 4, [{oad1, oad2}]) ==
             {:ok, {:then_get_list, [{oad1, {:dar, 0}, oad2, {:data, {:unsigned, 1}}}]},
              %{follow_report: nil, time_tag: nil}}

    assert {:ok, act_req} = Action.encode_then_get_request(5, [{omd, nil, oad2, 1}])
    assert <<0x07, 3, 5, 1, ^omd::binary, 0, ^oad2::binary, 1, 0>> = act_req

    act_resp = <<0x87, 3, 5, 1, omd::binary, 0, 0, oad2::binary, 1, 17, 7, 0, 0>>

    assert Action.then_get_response(act_resp, 5, [{omd, oad2}]) ==
             {:ok, {:then_get_list, [{omd, {:action, 0, nil}, oad2, {:data, {:unsigned, 7}}}]},
              %{follow_report: nil, time_tag: nil}}
  end
end
