defmodule Forka.Backoffice.AdminNotifierTest do
  use Forka.DataCase, async: true

  alias Forka.Backoffice.AdminNotifier

  setup do
    # Even if the calling process runs in pt_BR, admin mail stays English.
    Gettext.put_locale(ForkaWeb.Gettext, "pt_BR")
    Gettext.put_locale(Forka.Gettext, "pt_BR")
    %{admin: build(:admin, email: "ana@example.com")}
  end

  test "AC-04: the admin password-reset email is in English", %{admin: admin} do
    url = "https://forka.example/admin/reset_password/TOKEN"

    assert {:ok, email} = AdminNotifier.deliver_reset_password_instructions(admin, url)

    assert email.to == [{"", "ana@example.com"}]
    assert email.from == {"Forka", "contact@example.com"}
    assert email.subject == "Reset your Forka admin password"

    assert email.text_body == """
           Hi ana@example.com,

           We got a request to reset the password of your Forka admin account. To choose a new password, open the link below:

           https://forka.example/admin/reset_password/TOKEN

           The link works for 24 hours and only once.

           If you did not ask for this, ignore this email: your password stays the same.
           """

    assert_receive {:email, ^email}
  end

  test "AC-04: the admin email-change email is in English and goes to the new address", %{
    admin: admin
  } do
    url = "https://forka.example/admin/settings/confirm_email/TOKEN"

    assert {:ok, email} =
             AdminNotifier.deliver_update_email_instructions(
               %{admin | email: "ana.new@example.com"},
               url
             )

    assert email.to == [{"", "ana.new@example.com"}]
    assert email.subject == "Confirm your new Forka admin email"

    assert email.text_body == """
           Hi ana.new@example.com,

           To use this address on your Forka admin account, open the link below:

           https://forka.example/admin/settings/confirm_email/TOKEN

           The link works for 7 days and only once.

           If you did not ask for this change, ignore this email: your account stays as it is.
           """
  end
end
