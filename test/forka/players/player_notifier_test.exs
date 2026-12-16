defmodule Forka.Players.PlayerNotifierTest do
  use Forka.DataCase, async: true

  alias Forka.Players.PlayerNotifier

  setup do
    # The page that triggers the mail may run in any locale; the mail must not follow it.
    Gettext.put_locale(ForkaWeb.Gettext, "en")
    Gettext.put_locale(Forka.Gettext, "en")
    %{player: build(:player, username: "lia", email: "lia@example.com")}
  end

  test "AC-04: the password-reset email is in Portuguese", %{player: player} do
    url = "https://forka.example/players/reset_password/TOKEN"

    assert {:ok, email} = PlayerNotifier.deliver_reset_password_instructions(player, url)

    assert email.to == [{"", "lia@example.com"}]
    assert email.from == {"Forka", "contact@example.com"}
    assert email.subject == "Redefina sua senha do Forka"

    assert email.text_body == """
           Olá, lia!

           Recebemos um pedido para redefinir a senha da sua conta no Forka. Para criar uma nova senha, abra o link abaixo:

           https://forka.example/players/reset_password/TOKEN

           O link vale por 24 horas e só pode ser usado uma vez.

           Se você não fez esse pedido, ignore este e-mail: sua senha continua a mesma.
           """

    assert_received {:email, ^email}
  end

  test "AC-04: the email-change email is in Portuguese and goes to the new address", %{
    player: player
  } do
    url = "https://forka.example/players/settings/confirm_email/TOKEN"
    new_address = %{player | email: "lia.nova@example.com"}

    assert {:ok, email} = PlayerNotifier.deliver_update_email_instructions(new_address, url)

    assert email.to == [{"", "lia.nova@example.com"}]
    assert email.from == {"Forka", "contact@example.com"}
    assert email.subject == "Confirme seu novo e-mail no Forka"

    assert email.text_body == """
           Olá, lia!

           Para usar este endereço na sua conta do Forka, abra o link abaixo:

           https://forka.example/players/settings/confirm_email/TOKEN

           O link vale por 7 dias e só pode ser usado uma vez.

           Se você não pediu essa troca, ignore este e-mail: nada muda na sua conta.
           """
  end
end
