defmodule ForkaWeb.LogRedaction do
  @moduledoc """
  Keeps a LiveView's join message out of crash reports (MAX-100).

  When a LiveView crashes while joining, OTP prints the message it was handling: the
  page's URL, which carries the token on a reset or email-change link, and the socket's
  session. This logger filter blanks both before the report is formatted. The exception
  and the stack trace stay.

  It covers every LiveView rather than a list of paths, so a new token page needs
  nothing here.
  """

  @filtered "[FILTERED]"

  @doc "Adds the filter to the primary logger. Adding it again does nothing."
  def install do
    case :logger.add_primary_filter(__MODULE__, {&__MODULE__.filter/2, []}) do
      :ok -> :ok
      {:error, {:already_exist, __MODULE__}} -> :ok
    end
  end

  # OTP removes a filter that raises, so this only pattern matches.
  @doc false
  def filter(
        %{
          msg:
            {:report,
             %{
               label: {:gen_server, :terminate},
               last_message: {Phoenix.Channel, _payload, from, %Phoenix.Socket{}}
             } = report}
        } = event,
        _extra
      ) do
    last_message = {Phoenix.Channel, @filtered, from, @filtered}
    %{event | msg: {:report, %{report | last_message: last_message}}}
  end

  def filter(_event, _extra), do: :ignore
end
