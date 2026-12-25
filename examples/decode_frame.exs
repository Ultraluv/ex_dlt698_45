default_hex = "6817004305259448042324000EFC05010100000200005FDA16"
input = System.argv() |> List.first() || default_hex

case ExDlt69845.inspect_frame(input) do
  {:ok, _frame} ->
    :ok

  {:error, _reason} ->
    System.halt(1)
end
