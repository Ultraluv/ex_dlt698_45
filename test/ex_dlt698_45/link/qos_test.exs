defmodule ExDlt69845.Link.QoSTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.Frame
  alias ExDlt69845.Frame.Management
  alias ExDlt69845.Link.QoS

  test "QoS 1 tracks outgoing frames and produces/consumes ACK replies" do
    sender = QoS.new()
    receiver = QoS.new()

    req = %Frame{
      version: 2026,
      control: 0x04,
      management: %Management{qos: 1, sequence: 7},
      payload: <<1, 2, 3>>
    }

    assert {:await_ack, ^req, sender} = QoS.track_outgoing(sender, req)
    assert {:deliver, ^req, ack, _receiver} = QoS.handle_incoming(receiver, req)
    assert ack.control == 0x05
    assert ack.payload == <<>>
    assert {:acked, 7, sender} = QoS.handle_incoming(sender, ack)
    assert {:ignored, _} = QoS.handle_incoming(sender, ack)
  end

  test "QoS 2 follows DL/T 698.45-2026 Figure 21 three-step two-phase confirmation" do
    sender = QoS.new()
    receiver = QoS.new()

    req = %Frame{
      version: 2026,
      control: 0x04,
      management: %Management{qos: 2, sequence: 42},
      payload: <<0xAA>>
    }

    # Step 1: Sender stores and transmits request (0)
    assert {:await_qos2_ack, ^req, sender} = QoS.track_outgoing(sender, req)

    # Step 2: Receiver holds message without delivering yet and sends confirm (1)
    assert {:hold, ack, receiver} = QoS.handle_incoming(receiver, req)
    assert ack.control == 0x05

    # Retransmitted request is deduplicated and re-ACKed without double holding/delivering
    assert {:duplicate, ^ack, receiver} = QoS.handle_incoming(receiver, req)

    # Step 3: Sender discards stored frame and sends second confirmation (2)
    assert {:send_confirm, confirm, sender} = QoS.handle_incoming(sender, ack)
    assert confirm.control == 0x06
    assert {:ignored, _} = QoS.handle_incoming(sender, ack)

    # Receiver delivers the held frame only upon receiving second confirmation (2)
    assert {:deliver, ^req, nil, receiver} = QoS.handle_incoming(receiver, confirm)
    assert {:ignored, _} = QoS.handle_incoming(receiver, confirm)
  end
end
