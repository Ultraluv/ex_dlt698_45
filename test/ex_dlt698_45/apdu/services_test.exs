defmodule ExDlt69845.APDU.ServicesTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.APDU.{Action, Connect, Link, Release, Set}
  alias ExDlt69845.DAR

  test "DAR maps standard codes and ok? helper" do
    assert DAR.ok?(0)
    refute DAR.ok?(3)
    assert DAR.name(0) == :ok
    assert DAR.name(3) == :read_write_denied
    assert DAR.name(32) == :invalid_time_tag
    assert DAR.name(255) == :other
    assert DAR.name(100) == :unknown
  end

  test "LINK-Request and LINK-Response match Annex D.1.1 vectors" do
    req_wire = Base.decode16!("01000000B407E005130408050000A4")
    req_time = Base.decode16!("07E005130408050000A4")

    assert Link.encode_request(0, :login, 180, req_time) == {:ok, req_wire}

    assert Link.decode_request(req_wire) ==
             {:ok, %{piid: 0, type: :login, heartbeat: 180, request_time: req_time}}

    resp_wire =
      Base.decode16!("81008007E0051304080500008907E0051304080501025F07E005130408050202DA")

    expected_resp = %{
      clock_trusted?: true,
      result: 0,
      request_time: Base.decode16!("07E00513040805000089"),
      received_time: Base.decode16!("07E0051304080501025F"),
      response_time: Base.decode16!("07E005130408050202DA")
    }

    assert Link.decode_response(resp_wire) == {:ok, {0, expected_resp}}
    assert Link.encode_response(0, expected_resp) == {:ok, resp_wire}
    assert {:error, :invalid_link_request} = Link.decode_request(<<0x01, 0, 9, 0::96>>)
    assert {:error, :invalid_link_response} = Link.decode_response(<<0x81, 0, 0x08, 0::240>>)
  end

  test "CONNECT-Request and CONNECT-Response match Annex D.2 vectors" do
    req_wire =
      Base.decode16!(
        "02000010FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF04000400010400000000640000"
      )

    assert Connect.encode_request(0) == {:ok, req_wire}

    resp_wire =
      Base.decode16!(
        "8200544F5053303130323136303733313031303231363037333100000000000000000010FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF040004000104000000006400000000"
      )

    assert {:ok, {0, parsed, %{follow_report: nil, time_tag: nil}}} =
             Connect.decode_response(resp_wire)

    assert parsed.factory_version.vendor_code == "TOPS"
    assert parsed.factory_version.software_version == "0102"
    assert parsed.factory_version.software_date == "160731"
    assert parsed.factory_version.hardware_version == "0102"
    assert parsed.factory_version.hardware_date == "160731"
    assert parsed.factory_version.vendor_extension == <<0::64>>
    assert parsed.version == 0x0010
    assert parsed.max_send_frame == 1024
    assert parsed.max_receive_frame == 1024
    assert parsed.max_receive_window == 1
    assert parsed.max_apdu_size == 1024
    assert parsed.timeout == 100
    assert parsed.result == 0
    assert parsed.auth_info == nil
  end

  test "RELEASE request, response, and notification match specification vectors" do
    assert Release.encode_request(1) == {:ok, Base.decode16!("030100")}

    assert Release.response(Base.decode16!("8301000000"), 1) ==
             {:ok, {:release, 0}, %{follow_report: nil, time_tag: nil}}

    notif_wire = Base.decode16!("840207E0051308050007E005130806000000")

    assert Release.decode_notification(notif_wire) ==
             {:ok,
              %{
                piid: 2,
                linked_time: Base.decode16!("07E00513080500"),
                server_time: Base.decode16!("07E00513080600")
              }, %{follow_report: nil, time_tag: nil}}
  end

  test "SET normal and list requests and responses match Annex D.4 vectors" do
    clock_oad = Base.decode16!("40000200")
    addr_oad = Base.decode16!("40010200")
    clock_val = {:date_time_s, Base.decode16!("07E00114101B0B")}
    addr_val = {:octet_string, Base.decode16!("000000000001")}

    assert Set.encode_request(2, clock_oad, clock_val) ==
             {:ok, Base.decode16!("060102400002001C07E00114101B0B00")}

    assert Set.response(Base.decode16!("86010240000200000000"), 2, clock_oad) ==
             {:ok, {:dar, 0}, %{follow_report: nil, time_tag: nil}}

    assert Set.encode_list_request(3, [{addr_oad, addr_val}, {clock_oad, clock_val}]) ==
             {:ok, Base.decode16!("06020302400102000906000000000001400002001C07E00114101B0B00")}

    assert Set.response(
             Base.decode16!("86020302400102000040000200000000"),
             3,
             [addr_oad, clock_oad]
           ) ==
             {:ok, {:list, [{addr_oad, {:dar, 0}}, {clock_oad, {:dar, 0}}]},
              %{follow_report: nil, time_tag: nil}}
  end

  test "ACTION normal and list requests and responses match Annex D.5.1 vectors" do
    omd = Base.decode16!("00100100")

    assert Action.encode_request(5, omd, {:integer, 0}) ==
             {:ok, Base.decode16!("070105001001000F0000")}

    assert Action.response(Base.decode16!("8701050010010000000000"), 5, omd) ==
             {:ok, {:action, 0, nil}, %{follow_report: nil, time_tag: nil}}

    omd2 = Base.decode16!("00200100")

    assert {:ok, list_req} =
             Action.encode_list_request(6, [{omd, {:integer, 0}}, {omd2, nil}])

    assert list_req == Base.decode16!("07020602001001000F00002001000000")

    list_resp = Base.decode16!("87020602001001000000002001000001000000")

    assert Action.response(list_resp, 6, [omd, omd2]) ==
             {:ok, {:list, [{omd, {:action, 0, nil}}, {omd2, {:action, 0, {:data, nil}}}]},
              %{follow_report: nil, time_tag: nil}}
  end
end
