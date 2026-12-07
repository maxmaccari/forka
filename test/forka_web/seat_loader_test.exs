defmodule ForkaWeb.SeatLoaderTest do
  use ForkaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Forka.Games.RoomLobby
  alias Forka.Scope
  alias ForkaWeb.SeatLoader
  alias ForkaWeb.SeatLoaderProbeLive
  alias Phoenix.LiveView.Socket

  setup do
    Gettext.put_locale(ForkaWeb.Gettext, "pt_BR")
    :ok
  end

  defp seat(name),
    do: %RoomLobby{id: Ecto.UUID.generate(), name: name, status: :lobby, players: []}

  # Mounts the probe and returns it with the task running the connected mount's read.
  defp open_probe(conn) do
    scope = Scope.for_player(build(:player))

    {:ok, lv, _html} =
      live_isolated(conn, SeatLoaderProbeLive, session: %{"test_pid" => self(), "scope" => scope})

    assert_receive {:seat_read, task, ^scope}
    {lv, task}
  end

  defp reply(task, reply), do: send(task, {:seat_reply, reply})

  # A socket that is not connected, like the static render.
  defp bare_socket(assigns) do
    %Socket{
      assigns:
        Map.merge(
          %{__changed__: %{}, flash: %{}, current_scope: Scope.for_player(build(:player))},
          assigns
        ),
      private: %{lifecycle: %Phoenix.LiveView.Lifecycle{}, live_temp: %{}}
    }
  end

  describe "a connected load" do
    test "shows the skeleton, then the seat that loads", %{conn: conn} do
      {lv, task} = open_probe(conn)
      assert has_element?(lv, "#seat-loading")
      assert has_element?(lv, "#probe-state", "loading")

      reply(task, {:ok, seat("Sala da Lia")})
      render_async(lv)

      assert has_element?(lv, "#probe-seat", "Sala da Lia")
      assert has_element?(lv, "#probe-state", "loaded")
      refute has_element?(lv, "#seat-loading")
      refute has_element?(lv, "#seat-read-failed")
      refute has_element?(lv, "#probe-flash", "A sala demorou demais")
    end

    test "a player with no seat ends loaded and empty", %{conn: conn} do
      {lv, task} = open_probe(conn)

      reply(task, {:error, :not_seated})
      render_async(lv)

      assert has_element?(lv, "#probe-state", "loaded")
      refute has_element?(lv, "#probe-seat")
      refute has_element?(lv, "#seat-loading")
      refute has_element?(lv, "#seat-read-failed")
    end

    test "a timeout flashes and shows the retry", %{conn: conn} do
      {lv, task} = open_probe(conn)

      reply(task, {:error, :timeout})
      render_async(lv)

      assert has_element?(lv, "#probe-flash", "A sala demorou demais")
      assert has_element?(lv, "#seat-read-failed #seat-retry")
      assert has_element?(lv, "#probe-state", "failed")
      refute has_element?(lv, "#seat-loading")
      refute has_element?(lv, "#probe-seat")
    end

    @tag :capture_log
    test "a read that raises ends failed with the retry", %{conn: conn} do
      {lv, task} = open_probe(conn)

      reply(task, :raise)
      # The task logs its crash before it ends, which can pass 100 ms in a busy suite.
      render_async(lv, 1_000)

      assert has_element?(lv, "#probe-flash", "A sala demorou demais")
      assert has_element?(lv, "#seat-read-failed #seat-retry")
      assert has_element?(lv, "#probe-state", "failed")
    end

    @tag :capture_log
    test "a read that exits ends failed with the retry", %{conn: conn} do
      {lv, task} = open_probe(conn)

      reply(task, :exit)
      # The task logs its crash before it ends, which can pass 100 ms in a busy suite.
      render_async(lv, 1_000)

      assert has_element?(lv, "#probe-flash", "A sala demorou demais")
      assert has_element?(lv, "#seat-read-failed #seat-retry")
      assert has_element?(lv, "#probe-state", "failed")
    end

    test "retry reads again and shows the seat", %{conn: conn} do
      {lv, task} = open_probe(conn)
      reply(task, {:error, :timeout})
      render_async(lv)

      lv |> element("#seat-retry") |> render_click()
      assert_receive {:seat_read, retry_task, _scope}
      assert has_element?(lv, "#seat-loading")
      refute has_element?(lv, "#seat-read-failed")

      reply(retry_task, {:ok, seat("Sala da Lia")})
      render_async(lv)

      assert has_element?(lv, "#probe-seat", "Sala da Lia")
      assert has_element?(lv, "#probe-state", "loaded")
      refute has_element?(lv, "#seat-read-failed")
    end
  end

  describe "apply_result/2" do
    test "a missing seat clears the seat on screen" do
      socket =
        bare_socket(%{seat: seat("Sala da Lia"), seat_state: :loaded})
        |> SeatLoader.apply_result({:error, :not_seated})

      assert socket.assigns.seat == nil
      assert socket.assigns.seat_state == :loaded
      assert socket.assigns.flash == %{}
    end

    test "a timeout keeps a seat already on screen" do
      lobby = seat("Sala da Lia")

      socket =
        bare_socket(%{seat: lobby, seat_state: :loaded})
        |> SeatLoader.apply_result({:error, :timeout})

      assert socket.assigns.seat == lobby
      assert socket.assigns.seat_state == :loaded
      assert Phoenix.Flash.get(socket.assigns.flash, :error) =~ "A sala demorou demais"
    end
  end

  describe "retry/2" do
    test "retry does nothing unless the read failed" do
      for state <- [:loading, :loaded] do
        socket = bare_socket(%{seat: nil, seat_state: state})
        assert SeatLoader.retry(socket, fn _scope -> flunk("read again") end) == socket
      end
    end
  end

  describe "mount/2 in the static render" do
    test "a guest gets no seat and no read" do
      socket =
        SeatLoader.mount(bare_socket(%{current_scope: nil}), fn _scope ->
          flunk("read a guest's seat")
        end)

      assert socket.assigns.seat == nil
      assert socket.assigns.seat_state == :loaded
    end

    test "a static read that times out starts failed" do
      socket = SeatLoader.mount(bare_socket(%{}), fn _scope -> {:error, :timeout} end)

      assert socket.assigns.seat == nil
      assert socket.assigns.seat_state == :failed
      assert Phoenix.Flash.get(socket.assigns.flash, :error) =~ "A sala demorou demais"
    end
  end
end
