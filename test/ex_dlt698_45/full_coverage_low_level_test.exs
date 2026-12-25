defmodule ExDlt69845.FullCoverageLowLevelTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.{APDU, Codec, Frame, Framer, ObjectId, Query, Telemetry}
  alias ExDlt69845.APDU.{Action, Data, Get, Link, Proxy, Security, Set}
  alias ExDlt69845.Codec.Fields
  alias ExDlt69845.Frame.{Address, Fragment, Management}
  alias ExDlt69845.Link.{Fragmenter, QoS}

  @oad1 <<0x20, 0x0F, 0x02, 0x00>>
  @oad2 <<0x20, 0x00, 0x02, 0x01>>
  @omd1 <<0x00, 0x10, 0x01, 0x00>>
  @port_oad <<0xF2, 0x01, 0x02, 0x01>>
  @addr %Address{server: <<1, 2, 3, 4, 5, 6>>}

  test "100% coverage for Codec, Fields, V2017, V2026, Framer, Fragmenter, QoS, ObjectId, Query, Telemetry" do
    # Codec
    assert {:error, :invalid_input} = Codec.decode(123)

    # Codec.Fields
    assert {:error, :invalid_address} = Fields.encode_address(:bad, 2017)
    assert {:error, :invalid_address} = Fields.decode_address(<<>>, 2017)
    assert {:error, :invalid_address} = Fields.decode_address(<<0xC0, 0x01, 0x00>>, 2017)
    assert {:error, :invalid_fragment} = Fields.encode_fragment(:bad)
    assert {:error, :invalid_fragment} = Fields.decode_fragment(<<>>)

    # Codec.V2017
    assert {:error, :invalid_frame_options} =
             Codec.encode(%Frame{
               version: 2017,
               control: 0x43,
               address: @addr,
               pubsub: {:publish, "a"}
             })

    # 2017 ACK fragment with non-empty payload on decode
    ack_with_payload =
      <<0x68, 0x12, 0x00, 0x63, 0x05, 1, 2, 3, 4, 5, 6, 0>>

    hcs = Codec.CRC.checksum(binary_part(ack_with_payload, 1, 11))
    body = binary_part(ack_with_payload, 1, 11) <> <<hcs::little-16, 0x00, 0x80, 0x99>>
    fcs = Codec.CRC.checksum(body)

    assert {:error, :invalid_fragment} =
             Codec.decode(<<0x68, body::binary, fcs::little-16, 0x16>>)

    # Codec.V2026
    # Reserved bit in management byte (qos=3)
    bad_mgmt_hdr = <<0x0A, 0x00, 0x04, 0xC0, 0x00, 0x00>>
    bad_mgmt_hcs = Codec.CRC.checksum(bad_mgmt_hdr)
    bad_mgmt_body = bad_mgmt_hdr <> <<bad_mgmt_hcs::little-16>>
    bad_mgmt_fcs = Codec.CRC.checksum(bad_mgmt_body)

    assert {:error, :invalid_management} =
             Codec.decode(<<0x68, bad_mgmt_body::binary, bad_mgmt_fcs::little-16, 0x16>>)

    assert {:error, :invalid_pubsub} =
             Codec.encode(%Frame{
               version: 2026,
               control: 4,
               management: %Management{},
               pubsub: :bad
             })

    # 2026 pubsub without NUL terminator and invalid command code
    for pdu <- [<<0, "no_nul">>, <<9, "a", 0>>] do
      len = 7 + 3 + byte_size(pdu)
      hdr = <<len::little-16, 0x04, 0x00, 0x04, 0x00>>
      h = Codec.CRC.checksum(hdr)
      b = hdr <> <<h::little-16, pdu::binary>>
      f = Codec.CRC.checksum(b)
      assert {:error, :invalid_pubsub} = Codec.decode(<<0x68, b::binary, f::little-16, 0x16>>)
    end

    # Framer
    assert_raise ArgumentError, fn -> Framer.new(max_frame_bytes: 5) end
    {[], f} = Framer.feed(Framer.new(), <<0x68, 0x20, 0x00, 0x43, 0x05, 1, 2>>)
    assert {[], _} = Framer.frame_timeout(f)

    # Fragmenter remaining branches
    f2026_bad_first = %Frame{
      version: 2026,
      control: 4,
      management: %Management{},
      fragment: %Fragment{type: :first, sequence: 1},
      payload: <<1>>
    }

    assert {:error, :invalid_fragment, _} = Fragmenter.feed(Fragmenter.new(), f2026_bad_first)

    f2017_big_first = %Frame{
      version: 2017,
      control: 0x63,
      address: @addr,
      fragment: %Fragment{type: :first, sequence: 0},
      payload: <<1, 2, 3, 4, 5>>
    }

    assert {:error, :reassembly_limit_exceeded, _} =
             Fragmenter.feed(Fragmenter.new(max_assembled_bytes: 2), f2017_big_first)

    {:continue, 0, st} = Fragmenter.feed(Fragmenter.new(), f2017_big_first)
    wrong_seq = %{f2017_big_first | fragment: %Fragment{type: :middle, sequence: 5}}
    assert {:error, :unexpected_sequence, _} = Fragmenter.feed(st, wrong_seq)

    # QoS remaining branches
    q1_other = %Frame{version: 2026, control: 0x06, management: %Management{qos: 1, sequence: 1}}
    q2_other = %Frame{version: 2026, control: 0x07, management: %Management{qos: 2, sequence: 1}}
    assert {:ignored, _} = QoS.handle_incoming(QoS.new(), q1_other)
    assert {:ignored, _} = QoS.handle_incoming(QoS.new(), q2_other)

    # ObjectId remaining branches (0x prefix 2-byte OI and invalid hex string)
    assert {:ok, @oad1} = ObjectId.normalize_oad("0x200F")
    assert {:error, :invalid_oad} = ObjectId.normalize_oad("ZZZZZZZZ")

    # Query default opts & invalid address error pass-through
    assert {:ok, _} = Query.pack_get_request("123456789012", "200F")
    assert {:error, :invalid_address} = Query.pack_get_request("ZZZ", "200F")

    # Telemetry default context, non-atom error, and invalid raw_frame bytes
    Telemetry.set_raw_frame(true)
    on_exit(fn -> Telemetry.set_raw_frame(false) end)

    frame = %Frame{
      version: 2017,
      control: 0x43,
      address: @addr,
      payload: <<5, 1, 1, @oad1::binary, 0>>
    }

    {:ok, wire} = Codec.encode(frame)
    assert :ok = Telemetry.raw_decoded_frame(:tx, :tcp, frame, wire)
    assert :ok = Telemetry.raw_frame(:rx, :tcp, <<0x00, 0x01>>)

    assert :ok =
             Telemetry.operation(
               [:test, :op],
               System.monotonic_time(),
               {:error, {:nested, 1}},
               %{}
             )
  end

  test "100% coverage for APDU, Data, Get, Set, Action, Link, Proxy, Security" do
    # APDU.Data remaining branches
    # float32_bits decode/encode, float64 encode, false encode, long length encode (>=128)
    assert {:ok, {:float32_bits, 0x7FC00001}, <<>>} = Data.decode(<<23, 0x7FC00001::32>>)
    assert {:ok, <<23, 0x7FC00001::32>>} = Data.encode({:float32_bits, 0x7FC00001})
    assert {:ok, <<24, 1.5::float-64>>} = Data.encode({:float64, 1.5})
    assert {:ok, <<3, 0>>} = Data.encode(false)
    big = :binary.copy(<<0xAA>>, 130)
    assert {:ok, <<9, 0x81, 130, ^big::binary>>} = Data.encode({:octet_string, big})

    # VQDS missing trailing quality byte
    assert {:error, :invalid_data} = Data.decode(<<97, 0>>)

    # Bare decode/encode error branches
    assert {:error, :invalid_data} = Data.decode(<<82, 1, 2>>)
    assert {:error, :invalid_data} = Data.decode(<<93, 1, 2>>)
    assert {:error, :invalid_data} = Data.encode({:region, {:bad, nil, nil}})
    assert {:error, :invalid_data} = Data.encode({:rcsd, [:bad]})
    assert {:error, :invalid_data} = Data.encode({:road, {@oad1, [:bad]}})
    assert {:error, :invalid_data} = Data.encode({:array, [:bad]})
    assert {:error, :invalid_data} = Data.decode_rsd(<<2, 1, 2>>)
    assert {:error, :invalid_data} = Data.encode_rsd({:selector2, :bad, nil, nil, nil})
    assert {:error, :invalid_data} = Data.encode_rsd({:selector3, [:bad]})
    assert {:error, :invalid_data} = Data.encode_rsd({:selector11, [:bad]})
    assert {:error, :invalid_data} = Data.encode_ms({:user_type_regions, [:bad]})

    # Exact depth-limit hits inside read_region, write_region, read_ms, write_ms, write_rsd, APDU.decode_record_*
    wrap_31_arr_wire = :binary.copy(<<1, 1>>, 31)
    assert {:error, :data_depth_limit} = Data.decode(wrap_31_arr_wire <> <<88, 0, 0, 0>>)
    assert {:error, :data_depth_limit} = Data.decode(wrap_31_arr_wire <> <<92, 5, 1, 0, 0, 0>>)

    assert {:error, :data_depth_limit} =
             Data.decode(wrap_31_arr_wire <> <<90, 1, @oad1::binary, 0>>)

    wrap_31 = fn inner -> Enum.reduce(1..31, inner, fn _, acc -> {:array, [acc]} end) end
    assert {:error, :data_depth_limit} = Data.encode(wrap_31.({:region, {0, nil, nil}}))

    assert {:error, :data_depth_limit} =
             Data.encode(wrap_31.({:ms, {:user_type_regions, [{0, nil, nil}]}}))

    assert {:error, :data_depth_limit} = Data.encode(wrap_31.({:rsd, {:selector1, @oad1, nil}}))

    # Propagated error inside read_ms(<<3>> / <<5..7>>) and read_rsd(<<3>>)
    assert {:error, :invalid_data} = Data.decode_ms(<<3, 1, 1, 0x05, 0, 0>>)
    assert {:error, :invalid_data} = Data.decode_ms(<<5, 1, 99, 0, 0>>)
    assert {:error, :unsupported_data_type} = Data.decode_rsd(<<3, 1, @oad1::binary, 99, 0, 0>>)

    # Improper lists hit defensive base clauses in list encoders
    assert {:error, :invalid_data} = Data.encode({:array, [nil | :bad]})
    assert {:error, :invalid_data} = Data.encode({:rcsd, [{:oad, @oad1} | :bad]})

    assert {:error, :invalid_data} =
             Data.encode_rsd({:selector3, [{@oad1, nil, nil, nil} | :bad]})

    assert {:error, :invalid_data} = Data.encode_rsd({:selector11, [:none | :bad]})
    assert {:error, :invalid_data} = Data.encode_ms({:user_type_regions, [{0, nil, nil} | :bad]})

    # APDU shared module remaining branches
    deep_cell = :binary.copy(<<1, 1>>, 33) <> <<0>>
    rec_with_deep_cell = <<@oad1::binary, 1, 0, @oad1::binary, 1, 1, deep_cell::binary>>
    assert {:error, :data_depth_limit} = APDU.decode_record_result(rec_with_deep_cell, :err)
    assert {:error, :err} = APDU.decode_record_result(<<1, 2>>, :err)
    assert {:error, :err} = APDU.decode_normal_list(<<1, 1, 2, 3, 4, 5, 6>>, :err)

    assert {:error, :err} =
             APDU.decode_normal_list(
               <<2, @oad1::binary, 1, 9, 8, 1, 2, 3, 4, 5, 6, 7, 8, 1, 2>>,
               :err
             )

    assert {:error, :err} = APDU.decode_record_result(<<@oad1::binary, 0, 9>>, :err)

    # APDU.Get remaining branches
    assert :unmatched =
             Get.response(<<0x85, 2, 1, 2, @oad1::binary, 0, 0, @oad2::binary, 0, 0, 0, 0>>, 1, [
               @oad1
             ])

    assert {:error, :invalid_data} = Get.response(<<0x85, 2, 1, 0xFF>>, 1, [@oad1])
    assert :unmatched = Get.response(<<0x85, 2, 1, 1, @oad2::binary, 0, 0, 0, 0>>, 1, [@oad1])
    assert {:error, :invalid_get_response} = Get.response(<<0x85, 2, 1, 1, 1, 2>>, 1, [@oad1])

    assert {:error, :invalid_get_response} =
             Get.record_list_response(<<0x85, 4, 1, 0xFF>>, 1, [@oad1])

    assert {:error, :invalid_get_response} =
             Get.md5_response(<<0x85, 6, 1, @oad1::binary, 9>>, 1, @oad1)

    assert {:error, :invalid_get_request} = Get.encode_record_list_request(1, [:bad])
    assert {:error, :invalid_get_response} = Get.next_response(<<0x85, 5, 1, 1, 0, 1, 9>>, 1)

    # APDU.Link remaining branch
    assert {:ok, {:remote_error, 2}, _} = Link.response(<<0xEE, 1, 2, 0, 0>>, 1)

    # APDU.Set remaining branches
    assert {:error, :invalid_set_request} = Set.encode_list_request(99, [{@oad1, nil}])

    assert :unmatched =
             Set.response(<<0x86, 2, 1, 2, @oad1::binary, 0, @oad2::binary, 0, 0, 0>>, 1, [@oad1])

    assert :unmatched = Set.then_get_response(<<0x86, 3, 1, 2, 0>>, 1, [{@oad1, @oad2}])
    assert {:error, :invalid_set_request} = Set.encode_then_get_request(1, [:bad])

    # APDU.Action remaining branches
    assert :unmatched =
             Action.response(
               <<0x87, 2, 1, 2, @omd1::binary, 0, 0, @omd1::binary, 0, 0, 0, 0>>,
               1,
               [@omd1]
             )

    assert :unmatched = Action.then_get_response(<<0x87, 3, 1, 2, 0>>, 1, [{@omd1, @oad2}])
    assert {:error, :invalid_action_request} = Action.encode_list_request(1, [:bad])

    assert {:error, :invalid_action_response} =
             Action.response(<<0x87, 1, 1, @omd1::binary, 0, 9>>, 1, @omd1)

    assert {:error, :invalid_action_request} = Action.encode_then_get_request(1, [:bad])

    assert {:error, :invalid_action_response} =
             Action.then_get_response(<<0x87, 3, 1, 1, @omd1::binary, 0, 9>>, 1, [{@omd1, @oad2}])

    assert {:error, :invalid_action_response} =
             Action.then_get_response(<<0x87, 3, 1, 1, 0>>, 1, [{@omd1, @oad2}])

    # APDU.Proxy remaining branches
    assert {:ok, {:dar, 4}, _} =
             Proxy.trans_command_response(
               <<0x89, 7, 1, @port_oad::binary, 0, 4, 0, 0>>,
               1,
               @port_oad
             )

    assert {:error, :invalid_proxy_request} = Proxy.encode_get_list_request(1, 10, [:bad])

    # APDU.Security remaining branches
    assert {:error, :invalid_security_request} =
             Security.encode_request(%{body: :bad, auth: {:rn, <<1>>}})

    assert {:error, :invalid_security_request} =
             Security.encode_request(%{body: {:plaintext, <<1>>}, auth: :bad})

    assert {:error, :invalid_security_request} = Security.decode_request(<<0x10, 0, 1, 1, 9>>)

    assert {:error, :invalid_security_response} =
             Security.encode_response(%{body: :bad, mac: nil})

    assert {:error, :invalid_security_response} =
             Security.encode_response(%{body: {:dar, 1}, mac: :bad})
  end
end
