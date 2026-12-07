defmodule ForkaWeb.SeatLoader do
  @moduledoc """
  Loads the room a player is seated in, the same way on every page that shows it: the room
  list, the invite page and the room form.

  The page owns two assigns: `:seat` (a `Forka.Games.RoomLobby` or `nil`) and
  `:seat_state`:

    * `:loaded` - the seat is known; `nil` means no seat.
    * `:loading` - the read is running.
    * `:failed` - the seat's room did not answer; the page shows
      `ForkaWeb.SeatComponents.seat_read_state/1` with Try again.

  A silent room is not an empty seat: a timeout, or a read that ends abnormally, flashes
  the timeout message, keeps a seat already on screen, and turns a seat never loaded into
  `:failed`. The static render reads once; the connected mount reads in the `:load_seat`
  task, so a slow room never outlasts the socket join.

  In the page:

      def mount(_params, _session, socket),
        do: {:ok, SeatLoader.mount(socket, &Games.current_seat/1)}

      def handle_async(:load_seat, result, socket),
        do: {:noreply, SeatLoader.apply_load(socket, result)}

      def handle_event("retry_seat", _params, socket),
        do: {:noreply, SeatLoader.retry(socket, &Games.current_seat/1)}
  """
  use Gettext, backend: ForkaWeb.Gettext

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [connected?: 1, put_flash: 3, start_async: 3]

  alias Forka.Games.RoomLobby
  alias Forka.Scope
  alias Phoenix.LiveView.Socket

  @typedoc "Where the seat read stands."
  @type state :: :loaded | :loading | :failed

  @typedoc "What a seat read returns."
  @type result :: {:ok, RoomLobby.t()} | {:error, term()}

  @typedoc "Reads the viewer's seat, such as `Forka.Games.current_seat/1`."
  @type reader :: (Scope.t() -> result())

  @doc "Assigns a known empty seat: `seat: nil`, `seat_state: :loaded`."
  @spec init(Socket.t()) :: Socket.t()
  def init(socket), do: socket |> assign(:seat, nil) |> assign(:seat_state, :loaded)

  @doc """
  Loads the seat from `mount/3`: nothing for a guest, a read in place for the static
  render, and the `:load_seat` task for the connected mount.
  """
  @spec mount(Socket.t(), reader()) :: Socket.t()
  def mount(%Socket{assigns: %{current_scope: nil}} = socket, _reader), do: init(socket)

  def mount(socket, reader) do
    socket = socket |> init() |> assign(:seat_state, :loading)

    if connected?(socket),
      do: start(socket, reader),
      else: apply_result(socket, reader.(socket.assigns.current_scope))
  end

  @doc "Applies the end of the `:load_seat` task; a task that raised or exited counts as a timeout."
  @spec apply_load(Socket.t(), {:ok, result()} | {:exit, term()}) :: Socket.t()
  def apply_load(socket, {:ok, result}), do: apply_result(socket, result)
  def apply_load(socket, {:exit, _reason}), do: apply_result(socket, {:error, :timeout})

  @doc "Reads the seat again after a failed read; does nothing in any other state."
  @spec retry(Socket.t(), reader()) :: Socket.t()
  def retry(%Socket{assigns: %{seat_state: :failed}} = socket, reader), do: start(socket, reader)
  def retry(socket, _reader), do: socket

  @doc "Applies a seat read's result, for the load and for a page's own re-reads."
  @spec apply_result(Socket.t(), result()) :: Socket.t()
  def apply_result(socket, {:ok, %RoomLobby{} = seat}),
    do: socket |> assign(:seat, seat) |> assign(:seat_state, :loaded)

  def apply_result(socket, {:error, :timeout}) do
    socket
    |> put_flash(:error, gettext("The room took too long to respond. Try again."))
    |> assign(:seat_state, failed_state(socket.assigns.seat_state))
  end

  def apply_result(socket, {:error, _reason}),
    do: socket |> assign(:seat, nil) |> assign(:seat_state, :loaded)

  defp start(socket, reader) do
    scope = socket.assigns.current_scope

    socket
    |> assign(:seat_state, :loading)
    |> start_async(:load_seat, fn -> reader.(scope) end)
  end

  defp failed_state(:loaded), do: :loaded
  defp failed_state(_loading_or_failed), do: :failed
end
