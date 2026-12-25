alias ExDlt69845.{DAR, Server, Session}
alias ExDlt69845.Frame.Address

meter = %Address{server: <<0x12, 0x34, 0x56, 0x78, 0x90, 0x12>>}
freq_oad = <<0x20, 0x0F, 0x02, 0x00>>
volt_oad = <<0x20, 0x00, 0x02, 0x00>>
reset_omd = <<0x00, 0x10, 0x01, 0x00>>

{:ok, server} =
  Server.start_link(
    address: meter,
    objects: %{freq_oad => {:long_unsigned, 5000}},
    action_handler: fn ^reset_omd, {:integer, 0} -> {0, {:data, {:unsigned, 1}}} end
  )

port = Server.port(server)
IO.puts("Started ExDlt69845.Server on 127.0.0.1:#{port}")

for version <- [2017, 2026] do
  IO.puts("\n--- Running DL/T 698.45—#{version} session ---")

  {:ok, session} =
    Session.start_link(
      target: {{127, 0, 0, 1}, port},
      address: meter,
      client_options: [version: version]
    )

  {:ok, {:connect, conn}} = Session.connect(session)
  IO.puts("CONNECT result=#{conn.result} vendor=#{conn.factory_version.vendor_code}")

  {:ok, {:data, {:long_unsigned, freq}}} = Session.get(session, freq_oad)
  IO.puts("GET 200F0200 (frequency) = #{freq / 100} Hz")

  {:ok, {:dar, set_dar}} = Session.set(session, volt_oad, {:long_unsigned, 2205})
  IO.puts("SET 20000200 (voltage) = #{DAR.name(set_dar)} (#{set_dar})")

  {:ok, {:list, items}} = Session.get_list(session, [freq_oad, volt_oad])
  IO.inspect(items, label: "GET List")

  {:ok, {:action, act_dar, opt_data}} = Session.action(session, reset_omd, {:integer, 0})
  IO.puts("ACTION 00100100 = #{DAR.name(act_dar)}, data=#{inspect(opt_data)}")

  {:ok, {:release, rel}} = Session.release(session)
  IO.puts("RELEASE result=#{rel}")

  Session.close(session)
end

Server.stop(server)
IO.puts("\nDone.")
