defmodule Forka.MailerResendTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Swoosh.Email

  alias Forka.Mailer

  # Production's mail path, end to end: the HTTP client from config/prod.exs, Swoosh's Resend
  # adapter with the api_key config/runtime.exs sets (Cycle 6), and Forka.Mailer. Req.Test
  # stands for Resend's API, so no request leaves the machine.
  setup do
    previous_client = Application.get_env(:swoosh, :api_client)
    previous_mailer = Application.get_env(:forka, Forka.Mailer)
    prod_client = Config.Reader.read!("config/prod.exs", env: :prod)[:swoosh][:api_client]

    Application.put_env(:swoosh, :api_client, prod_client)

    Application.put_env(:forka, Forka.Mailer,
      adapter: Swoosh.Adapters.Resend,
      api_key: "re_test_key"
    )

    on_exit(fn ->
      Application.put_env(:swoosh, :api_client, previous_client)
      Application.put_env(:forka, Forka.Mailer, previous_mailer)
    end)

    %{prod_client: prod_client}
  end

  defp reset_email do
    new()
    |> to("lia@example.com")
    |> from({"Forka", "nao-responda@mail.forka.example"})
    |> subject("Redefina sua senha do Forka")
    |> text_body("Olá, lia!\n")
    |> put_private(:client_options, plug: {Req.Test, Forka.ResendStub})
  end

  test "D-1: production sends through Swoosh's Req client, with a response limit", %{
    prod_client: prod_client
  } do
    assert prod_client == Forka.Mailer.ApiClient
  end

  test "D-1: an email reaches Resend's API with the key and the email's fields" do
    test_pid = self()

    Req.Test.stub(Forka.ResendStub, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)

      send(
        test_pid,
        {:resend_request, conn.method, conn.request_path,
         Plug.Conn.get_req_header(conn, "authorization"), Jason.decode!(body)}
      )

      Req.Test.json(conn, %{"id" => "re_email_123"})
    end)

    email = reset_email()

    assert Mailer.deliver_or_warn(email) == {:ok, email}
    assert_received {:resend_request, "POST", "/emails", ["Bearer re_test_key"], body}
    assert body["from"] == "Forka <nao-responda@mail.forka.example>"
    assert body["to"] == ["lia@example.com"]
    assert body["subject"] == "Redefina sua senha do Forka"
    assert body["text"] == "Olá, lia!\n"
  end

  test "D-11: a Resend error comes back with its status" do
    Req.Test.stub(Forka.ResendStub, fn conn ->
      conn
      |> Plug.Conn.put_status(422)
      |> Req.Test.json(%{"name" => "validation_error", "message" => "lia@example.com"})
    end)

    assert {:error, {422, _body}} = Mailer.deliver_or_warn(reset_email())
  end

  test "S9: a Resend answer over the size limit is a delivery error, without its content" do
    Req.Test.stub(Forka.ResendStub, fn conn ->
      Req.Test.json(conn, %{"id" => String.duplicate("x", 70_000)})
    end)

    log =
      capture_log(fn ->
        assert Mailer.deliver_or_warn(reset_email()) == {:error, :response_too_large}
      end)

    assert log =~ "Email not sent"
    refute log =~ "xxxx"
  end
end
