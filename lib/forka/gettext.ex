defmodule Forka.Gettext do
  @moduledoc """
  Gettext backend for text the domain sends outside a request: the emails to players
  (MAX-100). `lib/forka/` must not use `ForkaWeb.Gettext`, so the domain has its own
  backend. Its catalogs live in `priv/gettext_mail`, apart from `priv/gettext`, because
  `mix gettext.extract` prunes every template under a backend's priv directory.
  """
  use Gettext.Backend, otp_app: :forka, priv: "priv/gettext_mail"
end
