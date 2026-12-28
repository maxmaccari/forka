defmodule Forka.TailwindDownloadTest do
  @moduledoc """
  `mix tailwind.install` downloads its binary from github.com, whose certificate chain
  has three intermediates. tailwind 0.5.2 allowed two, so CI and the Docker build failed
  (MAX-113).
  """
  # Loads a test CA into :public_key's VM-wide store.
  use ExUnit.Case, async: false

  # A version of its own, so the download never overwrites the real binary.
  @version "0.0.0-download-test"

  setup do
    on_exit(fn ->
      File.rm(Tailwind.bin_path(@version))
      :public_key.cacerts_clear()
    end)
  end

  @tag :tmp_dir
  test "downloads from a server whose chain has three intermediates", %{tmp_dir: tmp_dir} do
    {port, cacerts} = serve_over_tls("the binary")
    trust(cacerts, tmp_dir)

    assert :ok = Tailwind.install(url(port), @version)
    assert File.read!(Tailwind.bin_path(@version)) == "the binary"
  end

  @tag :capture_log
  test "refuses a server whose chain ends in an untrusted root" do
    {port, _cacerts} = serve_over_tls("the binary")

    assert_raise RuntimeError, ~r/unknown_ca/, fn -> Tailwind.install(url(port), @version) end
    refute File.exists?(Tailwind.bin_path(@version))
  end

  defp url(port), do: "https://localhost:#{port}/tailwindcss"

  # One request, answered with `body`, under root -> 3 intermediates -> localhost.
  defp serve_over_tls(body) do
    {:ok, _} = Application.ensure_all_started(:ssl)

    key = [key: {:namedCurve, :secp256r1}, digest: :sha256]
    localhost = {:Extension, {2, 5, 29, 17}, false, [dNSName: ~c"localhost"]}

    %{server_config: server, client_config: client} =
      :public_key.pkix_test_data(%{
        server_chain: %{
          root: key,
          intermediates: [key, key, key],
          peer: [{:extensions, [localhost]} | key]
        },
        client_chain: %{root: key, intermediates: [], peer: key}
      })

    {:ok, listener} = :ssl.listen(0, [active: false, mode: :binary] ++ server)
    {:ok, {_address, port}} = :ssl.sockname(listener)

    start_supervised!({Task, fn -> answer(listener, body) end})

    {port, client[:cacerts]}
  end

  defp answer(listener, body) do
    {:ok, transport} = :ssl.transport_accept(listener)

    # A client that refuses the chain fails the handshake; the assertion reports it.
    with {:ok, socket} <- :ssl.handshake(transport),
         {:ok, _request} <- :ssl.recv(socket, 0) do
      :ssl.send(socket, [
        "HTTP/1.1 200 OK\r\ncontent-length: #{byte_size(body)}\r\nconnection: close\r\n\r\n",
        body
      ])

      :ssl.close(socket)
    end
  end

  # The installer reads `:public_key.cacerts_get/0`, so the test CA goes in that store.
  defp trust(cacerts, tmp_dir) do
    path = Path.join(tmp_dir, "ca.pem")
    entries = Enum.map(cacerts, &{:Certificate, &1, :not_encrypted})
    File.write!(path, :public_key.pem_encode(entries))

    :ok = :public_key.cacerts_load(String.to_charlist(path))
  end
end
