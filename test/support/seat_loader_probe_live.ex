defmodule ForkaWeb.SeatLoaderProbeLive do
  @moduledoc false
  # A bare LiveView for `ForkaWeb.SeatLoaderTest`. Its reader reports each read to the test
  # and waits for the test's answer, so a test decides what the read returns and when.
  use ForkaWeb, :live_view

  alias ForkaWeb.SeatLoader

  @impl true
  def mount(_params, %{"test_pid" => test_pid, "scope" => scope}, socket) do
    Gettext.put_locale(ForkaWeb.Gettext, "pt_BR")

    socket =
      socket
      |> assign(:current_scope, scope)
      |> assign(:test_pid, test_pid)

    if connected?(socket) do
      {:ok, SeatLoader.mount(socket, reader(test_pid))}
    else
      {:ok, SeatLoader.init(socket)}
    end
  end

  @impl true
  def handle_async(:load_seat, result, socket),
    do: {:noreply, SeatLoader.apply_load(socket, result)}

  @impl true
  def handle_event("retry_seat", _params, socket),
    do: {:noreply, SeatLoader.retry(socket, reader(socket.assigns.test_pid))}

  @impl true
  def render(assigns) do
    ~H"""
    <div id="probe">
      <p id="probe-state">{@seat_state}</p>
      <p id="probe-flash">{Phoenix.Flash.get(@flash, :error)}</p>
      <p :if={@seat} id="probe-seat">{@seat.name}</p>
      <.seat_read_state :if={is_nil(@seat) and @seat_state != :loaded} state={@seat_state} />
    </div>
    """
  end

  defp reader(test_pid) do
    fn scope ->
      send(test_pid, {:seat_read, self(), scope})

      receive do
        {:seat_reply, :raise} -> raise "seat read crashed"
        {:seat_reply, :exit} -> exit(:seat_read_exited)
        {:seat_reply, reply} -> reply
      end
    end
  end
end
