defmodule ExDlt69845.Transport.TCP do
  @moduledoc "Passive binary TCP transport backed by OTP."
  @behaviour ExDlt69845.Transport

  @impl true
  def open({host, port}, opts) when is_integer(port) and port in 1..65_535 do
    host = if is_binary(host), do: String.to_charlist(host), else: host
    timeout = Keyword.get(opts, :timeout, 5_000)
    send_timeout = Keyword.get(opts, :send_timeout, 5_000)

    :gen_tcp.connect(
      host,
      port,
      [
        :binary,
        active: false,
        packet: :raw,
        send_timeout: send_timeout,
        send_timeout_close: true
      ],
      timeout
    )
  end

  def open(_, _), do: {:error, :invalid_target}

  @impl true
  def write(socket, bytes), do: :gen_tcp.send(socket, bytes)

  @impl true
  def read(socket, timeout), do: :gen_tcp.recv(socket, 0, timeout)

  @impl true
  def close(socket), do: :gen_tcp.close(socket)
end
