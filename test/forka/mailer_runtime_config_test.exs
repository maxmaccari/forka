defmodule Forka.MailerRuntimeConfigTest do
  use ExUnit.Case, async: false

  # Reads config/runtime.exs as production would. RESEND_API_KEY and MAIL_FROM default to ""
  # (Dotenvy's `:string?` reads "" as unset), so a developer's .env cannot leak into a case.
  @vars ~w(DATABASE_URL SECRET_KEY_BASE RESEND_API_KEY MAIL_FROM)

  defp prod_config(overrides) do
    previous = Map.new(@vars, &{&1, System.get_env(&1)})

    vars =
      Map.merge(
        %{
          "DATABASE_URL" => "ecto://user:pass@localhost/forka_prod",
          "SECRET_KEY_BASE" => String.duplicate("k", 64),
          "RESEND_API_KEY" => "",
          "MAIL_FROM" => ""
        },
        overrides
      )

    try do
      System.put_env(vars)
      Config.Reader.read!("config/runtime.exs", env: :prod, target: :host)
    after
      Enum.each(previous, fn
        {name, nil} -> System.delete_env(name)
        {name, value} -> System.put_env(name, value)
      end)
    end
  end

  test "D-1: with RESEND_API_KEY and MAIL_FROM, production sends through Resend from that address" do
    config =
      prod_config(%{
        "RESEND_API_KEY" => "re_test_key",
        "MAIL_FROM" => "nao-responda@mail.forka.example"
      })

    assert config[:forka][Forka.Mailer] == [
             adapter: Swoosh.Adapters.Resend,
             api_key: "re_test_key"
           ]

    assert config[:forka][:mail_from] == "nao-responda@mail.forka.example"
  end

  test "D-2: without RESEND_API_KEY, production boots with the mailer that sends nothing" do
    config = prod_config(%{"MAIL_FROM" => "nao-responda@mail.forka.example"})

    assert config[:forka][Forka.Mailer] == [adapter: Forka.Mailer.NotConfigured]
    assert config[:forka][:mail_from] == nil
  end

  test "D-2: without MAIL_FROM, production boots with the mailer that sends nothing" do
    config = prod_config(%{"RESEND_API_KEY" => "re_test_key"})

    assert config[:forka][Forka.Mailer] == [adapter: Forka.Mailer.NotConfigured]
  end
end
