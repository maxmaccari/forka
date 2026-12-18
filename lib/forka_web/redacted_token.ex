defmodule ForkaWeb.RedactedToken do
  @moduledoc """
  Holds a raw token from a link in a LiveView's assigns without letting it be printed:
  `inspect/1`, and so the socket state in a crash report, shows
  `#ForkaWeb.RedactedToken<...>` (MAX-100). Read the token with `.value`.
  """
  @derive {Inspect, only: []}
  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}
end
