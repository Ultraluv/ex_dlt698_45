defmodule ExDlt69845.FuzzTest do
  use ExUnit.Case, async: true

  alias ExDlt69845.Framer

  alias ExDlt69845.APDU.{
    Action,
    Connect,
    Data,
    Get,
    Link,
    Proxy,
    Release,
    Report,
    Security,
    Set
  }

  @seed {698, 45, 2026}
  @oad <<0x40, 0x01, 0x02, 0x00>>
  @omd <<0x00, 0x10, 0x01, 0x00>>

  @frame_seeds [
    Base.decode16!("6817004305259448042324000EFC05010100000200005FDA16"),
    Base.decode16!("681A00C30525944804232400B78F8501010000020000030000DCD016"),
    Base.decode16!("680C004400002A782C7B7DD04016"),
    Base.decode16!("681B00040001002EF30612345678901200000501014001020000705416"),
    Base.decode16!("6824002C9107007EAC733558C7D83356F434A69CA798625E62949557625633319B4933552A16")
  ]

  @apdu_seeds [
    Base.decode16!("01000000B407E005130408050000A4"),
    Base.decode16!("81008007E0051304080500008907E0051304080501025F07E005130408050202DA"),
    Base.decode16!(
      "8200544F5053303130323136303733313031303231363037333100000000000000000010FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF040004000104000000006400000000"
    ),
    Base.decode16!("8301000000"),
    Base.decode16!("840207E0051308050007E005130806000000"),
    Base.decode16!("850101400102000109061234567890120000"),
    Base.decode16!(
      "85030350040200020020210200000010020001011C07E001140000000105060000000006000000000600000000060000000006000000000000"
    ),
    Base.decode16!("86010240000200000000"),
    Base.decode16!("8701050010010000000000"),
    Base.decode16!("88010501200002000112096D0000"),
    Base.decode16!("890702F201020101030102030000"),
    Base.decode16!("100004010203040102AABB"),
    Base.decode16!("900003010203010002CCDD"),
    Base.decode16!("EE03020000")
  ]

  test "pure random and tag-prefixed binary fuzz never crashes any frame or APDU decoder" do
    rng = :rand.seed_s(:exsss, @seed)

    Enum.reduce(1..600, rng, fn i, rng ->
      {len, rng} = :rand.uniform_s(96, rng)
      {raw, rng} = random_bytes(len - 1, rng)

      # Mix pure random inputs with inputs starting with valid frame/APDU tags
      input =
        case rem(i, 4) do
          0 ->
            <<0x68, raw::binary>>

          1 ->
            <<0xFE, 0x68, raw::binary>>

          2 ->
            <<Enum.at(
                [0x01, 0x81, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x10, 0x90, 0xEE],
                rem(i, 13)
              ), raw::binary>>

          _ ->
            raw
        end

      assert_safe_decode(ExDlt69845.decode_frame(input))
      assert_safe_decode(Data.decode(input))
      assert_safe_decode(Data.decode_rsd(input))
      assert_safe_decode(Data.decode_csd(input))
      assert_safe_decode(Data.decode_rcsd(input))
      assert_safe_decode(Data.decode_ms(input))
      assert_safe_decode(Link.decode_request(input))
      assert_safe_decode(Link.decode_response(input))
      assert_safe_decode(Connect.decode_response(input))
      assert_safe_decode(Release.decode_notification(input))
      assert_safe_decode(Release.response(input, 1))
      assert_safe_decode(Get.response(input, 1, @oad))
      assert_safe_decode(Get.response(input, 1, [@oad]))
      assert_safe_decode(Get.record_response(input, 1, @oad))
      assert_safe_decode(Get.record_list_response(input, 1, [@oad]))
      assert_safe_decode(Get.next_response(input, 1))
      assert_safe_decode(Get.md5_response(input, 1, @oad))
      assert_safe_decode(Set.response(input, 1, @oad))
      assert_safe_decode(Set.then_get_response(input, 1, [{@oad, @oad}]))
      assert_safe_decode(Action.response(input, 1, @omd))
      assert_safe_decode(Action.then_get_response(input, 1, [{@omd, @oad}]))
      assert_safe_decode(Report.decode_notification(input))
      assert_safe_decode(Security.decode_request(input))
      assert_safe_decode(Security.decode_response(input))
      assert_safe_decode(Proxy.get_list_response(input, 1))
      assert_safe_decode(Proxy.trans_command_response(input, 1, @oad))

      rng
    end)
  end

  test "mutation fuzzing of valid frames and APDUs never crashes" do
    rng = :rand.seed_s(:exsss, {1, 2, 3})

    rng =
      Enum.reduce(@frame_seeds, rng, fn seed, rng ->
        Enum.reduce(1..40, rng, fn _, rng ->
          {mutated, rng} = mutate_binary(seed, rng)
          assert_safe_decode(ExDlt69845.decode_frame(mutated))
          {frames, framer} = Framer.feed(Framer.new(), mutated)
          assert is_list(frames)
          {rescued, _} = Framer.frame_timeout(framer)
          assert is_list(rescued)
          rng
        end)
      end)

    Enum.reduce(@apdu_seeds, rng, fn seed, rng ->
      Enum.reduce(1..30, rng, fn _, rng ->
        {mutated, rng} = mutate_binary(seed, rng)
        assert_safe_decode(Data.decode(mutated))
        assert_safe_decode(Link.decode_request(mutated))
        assert_safe_decode(Link.decode_response(mutated))
        assert_safe_decode(Connect.decode_response(mutated))
        assert_safe_decode(Release.decode_notification(mutated))
        assert_safe_decode(Get.response(mutated, 1, @oad))
        assert_safe_decode(Get.record_response(mutated, 3, Base.decode16!("50040200")))
        assert_safe_decode(Set.response(mutated, 2, Base.decode16!("40000200")))
        assert_safe_decode(Action.response(mutated, 5, @omd))
        assert_safe_decode(Report.decode_notification(mutated))
        assert_safe_decode(Security.decode_request(mutated))
        assert_safe_decode(Security.decode_response(mutated))
        assert_safe_decode(Proxy.trans_command_response(mutated, 2, Base.decode16!("F2010201")))
        rng
      end)
    end)
  end

  test "streaming noise and random chunking fuzz preserves all valid frames within buffer bounds" do
    rng = :rand.seed_s(:exsss, {99, 88, 77})
    limit = 4096

    Enum.reduce(1..150, rng, fn _, rng ->
      {frame_count, rng} = :rand.uniform_s(4, rng)
      {expected_wires, rng} = pick_n(@frame_seeds, frame_count, rng, [])

      # Interleave random noise (deliberately avoiding accidental valid CRC frames,
      # but including 0x68, 0xFE, and 0x16 delimiters) before, between, and after valid frames.
      {stream, rng} =
        Enum.reduce(expected_wires, {<<>>, rng}, fn wire, {acc, rng} ->
          {noise, rng} = random_noise(rng)
          {acc <> noise <> wire, rng}
        end)

      {tail_noise, rng} = random_noise(rng)
      full_stream = stream <> tail_noise

      {chunks, rng} = random_chunks(full_stream, rng, [])

      {decoded, framer} =
        Enum.reduce(chunks, {[], Framer.new(max_frame_bytes: limit)}, fn chunk, {acc, framer} ->
          {frames, next_framer} = Framer.feed(framer, chunk)
          assert byte_size(next_framer.buffer) <= limit
          {acc ++ frames, next_framer}
        end)

      {rescued, final_framer} = Framer.frame_timeout(framer)
      assert final_framer.buffer == <<>>

      all_frames = decoded ++ rescued

      expected_frames =
        Enum.map(expected_wires, fn wire ->
          {:ok, frame} = ExDlt69845.decode_frame(wire)
          frame
        end)

      assert all_frames == expected_frames
      rng
    end)
  end

  test "rejects A-XDR length bombs and deep recursion bombs without OOM or stack overflow" do
    huge_len = <<0x84, 0xFF, 0xFF, 0xFF, 0xFF>>
    large_len = <<0x84, 0x7F, 0xFF, 0xFF, 0xFF>>

    bombs = [
      <<9, huge_len::binary, 1, 2>>,
      <<4, huge_len::binary, 0>>,
      <<1, huge_len::binary, 0>>,
      <<2, large_len::binary, 0>>,
      <<82, @oad::binary, huge_len::binary>>,
      <<96, huge_len::binary>>,
      <<92, 2, huge_len::binary>>,
      <<92, 3, huge_len::binary>>,
      <<92, 4, huge_len::binary>>,
      <<92, 5, huge_len::binary>>,
      <<90, 3, huge_len::binary>>,
      <<90, 11, huge_len::binary>>
    ]

    for bomb <- bombs do
      assert {:error, _} = Data.decode(bomb)
    end

    assert {:error, _} = Security.decode_request(<<0x10, 0, huge_len::binary>>)
    assert {:error, _} = Report.decode_notification(<<0x88, 1, 1, huge_len::binary>>)
    assert {:error, _} = Proxy.get_list_response(<<0x89, 1, 1, huge_len::binary>>, 1)

    deep_rsd = <<90>> <> :binary.copy(<<11, 1>>, 40) <> <<0>>
    assert {:error, :data_depth_limit} = Data.decode(deep_rsd)

    deep_region = :binary.copy(<<88, 0>>, 40) <> <<0>>
    assert {:error, :data_depth_limit} = Data.decode(deep_region)

    deep_vqds = :binary.copy(<<97>>, 40) <> <<0>>
    assert {:error, :data_depth_limit} = Data.decode(deep_vqds)
  end

  defp assert_safe_decode(:unmatched), do: :ok
  defp assert_safe_decode({:ok, _}), do: :ok
  defp assert_safe_decode({:ok, _, _}), do: :ok
  defp assert_safe_decode({:error, reason}) when is_atom(reason), do: :ok
  defp assert_safe_decode(other), do: flunk("unexpected decoder return: #{inspect(other)}")

  defp random_bytes(0, rng), do: {<<>>, rng}

  defp random_bytes(n, rng) do
    {list, rng} =
      Enum.map_reduce(1..n, rng, fn _, r ->
        {b, r2} = :rand.uniform_s(256, r)
        {b - 1, r2}
      end)

    {:binary.list_to_bin(list), rng}
  end

  defp random_noise(rng) do
    {len, rng} = :rand.uniform_s(12, rng)

    {bytes, rng} =
      Enum.map_reduce(1..(len - 1)//1, rng, fn _, r ->
        {pick, r2} = :rand.uniform_s(8, r)

        byte =
          case pick do
            1 ->
              0x68

            2 ->
              0xFE

            3 ->
              0x16

            _ ->
              {v, _} = :rand.uniform_s(256, r2)
              v - 1
          end

        {byte, r2}
      end)

    {:binary.list_to_bin(bytes), rng}
  end

  defp mutate_binary(<<>>, rng), do: {<<0x68>>, rng}

  defp mutate_binary(bin, rng) do
    size = byte_size(bin)
    {op, rng} = :rand.uniform_s(5, rng)

    case op do
      1 ->
        # Single byte flip
        {idx, rng} = :rand.uniform_s(size, rng)
        {mask, rng} = :rand.uniform_s(255, rng)
        {prefix, <<b, suffix::binary>>} = :erlang.split_binary(bin, idx - 1)
        {<<prefix::binary, Bitwise.bxor(b, mask), suffix::binary>>, rng}

      2 ->
        # Truncate
        {cut, rng} = :rand.uniform_s(size, rng)
        {binary_part(bin, 0, cut - 1), rng}

      3 ->
        # Append random trailing bytes
        {extra, rng} = random_bytes(4, rng)
        {bin <> extra, rng}

      4 ->
        # Prepend random noise
        {extra, rng} = random_bytes(4, rng)
        {extra <> bin, rng}

      5 ->
        # Delete one byte
        {idx, rng} = :rand.uniform_s(size, rng)
        {prefix, <<_, suffix::binary>>} = :erlang.split_binary(bin, idx - 1)
        {prefix <> suffix, rng}
    end
  end

  defp pick_n(_list, 0, rng, acc), do: {Enum.reverse(acc), rng}

  defp pick_n(list, n, rng, acc) do
    {idx, rng} = :rand.uniform_s(length(list), rng)
    pick_n(list, n - 1, rng, [Enum.at(list, idx - 1) | acc])
  end

  defp random_chunks(<<>>, rng, acc), do: {Enum.reverse(acc), rng}

  defp random_chunks(bin, rng, acc) do
    {size, rng} = :rand.uniform_s(15, rng)
    take = min(size, byte_size(bin))
    {head, tail} = :erlang.split_binary(bin, take)
    random_chunks(tail, rng, [head | acc])
  end
end
