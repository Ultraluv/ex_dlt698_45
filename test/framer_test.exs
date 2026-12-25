defmodule ExDlt69845.FramerTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.{Frame, Framer}

  @v2017 Base.decode16!("6817004305259448042324000EFC05010100000200005FDA16")
  @v2026 Base.decode16!("680C004400002A782C7B7DD04016")

  test "handles every read boundary across noisy streams with frames of both versions" do
    stream = <<0xBE, 0xFE, 0xFE, @v2017::binary, @v2026::binary>>

    for offset <- 0..byte_size(stream) do
      {a, b} = :erlang.split_binary(stream, offset)
      {before, framer} = Framer.feed(Framer.new(), a)
      {later, _} = Framer.feed(framer, b)
      assert [%Frame{version: 2017}, %Frame{version: 2026}] = before ++ later
    end
  end

  test "rejects a false length with a bad HCS without waiting for the declared body" do
    <<0x68, _::16, rest::binary>> = @v2017
    false_length = <<0x68, 0x3FFF::little-16, rest::binary>>
    assert {[%Frame{version: 2026}], _} = Framer.feed(Framer.new(), false_length <> @v2026)
  end

  test "rejects a bad FCS and declared frames above the limit, with discard telemetry" do
    id = make_ref()
    event = [:ex_dlt698_45, :framer, :discard]
    :telemetry.attach(id, event, &__MODULE__.discard/4, self())
    on_exit(fn -> :telemetry.detach(id) end)

    {body, <<_fcs::little-16, 0x16>>} = :erlang.split_binary(@v2026, byte_size(@v2026) - 3)
    damaged = <<body::binary, 0::16, 0x16>>

    assert {[%Frame{version: 2026}], framer} =
             Framer.feed(
               Framer.new(max_frame_bytes: 20),
               @v2017 <> damaged <> @v2026 <> <<0x68, 0>>
             )

    assert_received {^event, %{frame_too_large: 1, checksum_frame: 1}, %{trigger: :scan}}
    assert {[], _} = Framer.feed(Framer.reset(framer), <<>>)
    assert_received {^event, %{partial_bytes: 2}, %{trigger: :reset}}
  end

  def discard(event, counters, metadata, pid) do
    if pid == self(), do: send(pid, {event, counters, metadata})
  end
end
