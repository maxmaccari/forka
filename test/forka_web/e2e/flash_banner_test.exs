defmodule ForkaWeb.E2E.FlashBannerTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: true` because these tests
  # never start a `GameServer` or depend on `"game_list"` broadcasts.
  use ForkaWeb.E2ECase, async: true

  import Ecto.Query

  alias Forka.Games.Schemas.Game
  alias Forka.Repo
  alias PhoenixTest.Playwright.Config
  alias PlaywrightEx.{Connection, Page, Route, Supervisor}

  test "AC-01: desktop flash slot clears account menu, passes clicks when empty, and sticks on scroll and disconnect",
       %{conn: conn} do
    host = insert(:player, username: "anfitriao")

    rooms =
      for i <- 1..21 do
        name = "Sala #{String.pad_leading(Integer.to_string(i), 2, "0")}"
        insert(:game, owner: host, name: name, status: :lobby)
      end

    player = insert(:player, username: "lia")

    session =
      conn
      |> log_in(player)
      |> assert_has("#rooms-live-status", text: "21 salas")
      |> assert_has("#flash-info", text: "Bem-vindo de volta!")
      |> click(~s|summary[aria-label="Conta"]|)
      |> assert_has("header details[open]")
      |> assert_has("header details", text: "Minha conta")
      |> assert_has("header details", text: "Sair")
      |> evaluate(
        """
        () => {
          const header = document.querySelector("header");
          const summary = document.querySelector('summary[aria-label="Conta"]');
          const dropdown = document.querySelector("header details > div");
          const group = document.querySelector("#flash-group");
          const flash = document.querySelector("#flash-info");
          const main = document.querySelector("main");
          const heading = document.querySelector("main h1");

          const headerRect = header.getBoundingClientRect();
          const summaryRect = summary.getBoundingClientRect();
          const dropdownRect = dropdown.getBoundingClientRect();
          const groupRect = group.getBoundingClientRect();
          const flashRect = flash.getBoundingClientRect();
          const mainRect = main.getBoundingClientRect();
          const headingRect = heading.getBoundingClientRect();

          window.__forkaBeforeDismiss = {
            groupHeight: Math.round(groupRect.height),
            mainTop: Math.round(mainRect.top),
            headingTop: Math.round(headingRect.top)
          };

          const overlapLeft = Math.max(dropdownRect.left, flashRect.left);
          const overlapRight = Math.min(dropdownRect.right, flashRect.right);
          const overlapTop = Math.max(dropdownRect.top, flashRect.top);
          const overlapBottom = Math.min(dropdownRect.bottom, flashRect.bottom);
          const topElAtDropdown = document.elementFromPoint(
            (overlapLeft + overlapRight) / 2,
            (overlapTop + overlapBottom) / 2
          );

          const groupZ = Number(getComputedStyle(group).zIndex);
          const headerZ = Number(getComputedStyle(header).zIndex);

          return {
            flashBelowHeader: Math.abs(flashRect.top - headerRect.bottom) <= 1,
            flashClearsAccountButton: flashRect.top >= summaryRect.bottom - 1,
            flashFitsSlot: Math.round(flashRect.height) === Math.round(groupRect.height),
            flashAboveMain: flashRect.bottom <= mainRect.top + 1,
            flashAboveHeading: flashRect.bottom <= headingRect.top + 1,
            dropdownOverlapsFlash: overlapRight > overlapLeft && overlapBottom > overlapTop,
            dropdownAboveFlash: Boolean(topElAtDropdown && dropdown.contains(topElAtDropdown)),
            groupBelowHeaderAndModals: groupZ < headerZ && groupZ < 50
          };
        }
        """,
        [is_function: true],
        fn layout ->
          assert layout["flashBelowHeader"],
                 "expected #flash-info directly below header, got: #{inspect(layout)}"

          assert layout["flashClearsAccountButton"],
                 "expected #flash-info below Conta button, got: #{inspect(layout)}"

          assert layout["flashFitsSlot"],
                 "expected #flash-info to fit inside #flash-group slot, got: #{inspect(layout)}"

          assert layout["flashAboveMain"],
                 "expected #flash-info not to overlap main, got: #{inspect(layout)}"

          assert layout["flashAboveHeading"],
                 "expected #flash-info not to overlap page heading, got: #{inspect(layout)}"

          assert layout["dropdownOverlapsFlash"],
                 "expected open dropdown to intersect banner, got: #{inspect(layout)}"

          assert layout["dropdownAboveFlash"],
                 "expected open dropdown above banner, got: #{inspect(layout)}"

          assert layout["groupBelowHeaderAndModals"],
                 "expected #flash-group z-index below header and z-50 modals, got: #{inspect(layout)}"
        end
      )
      |> click(~s|summary[aria-label="Conta"]|)
      |> refute_has("header details[open]")
      |> click(~s|#flash-info button[aria-label="fechar"]|)
      |> refute_has("#flash-info")
      |> evaluate(
        """
        () => {
          const group = document.querySelector("#flash-group");
          const main = document.querySelector("main");
          const heading = document.querySelector("main h1");
          return {
            before: window.__forkaBeforeDismiss,
            after: {
              groupHeight: Math.round(group.getBoundingClientRect().height),
              mainTop: Math.round(main.getBoundingClientRect().top),
              headingTop: Math.round(heading.getBoundingClientRect().top)
            }
          };
        }
        """,
        [is_function: true],
        fn %{
             "before" => before_dismiss,
             "after" => after_dismiss
           } ->
          assert after_dismiss["groupHeight"] == 64,
                 "expected reserved desktop slot height 64px after dismiss, got: #{inspect(after_dismiss)}"

          assert after_dismiss == before_dismiss,
                 "expected zero layout shift after dismiss (before: #{inspect(before_dismiss)}, after: #{inspect(after_dismiss)})"
        end
      )

    # Pick one listed room midway down the directory and archive only that room
    # in the database so clicking it while scrolled triggers a real in-place
    # put_flash(:error, ...) while keeping 20 open rooms for the reconnect check.
    session =
      evaluate(
        session,
        """
        () => {
          const buttons = Array.from(document.querySelectorAll('#rooms-list button[phx-click="join_room"]'));
          const targetBtn = buttons[6];
          targetBtn.setAttribute("data-test-under-slot", "true");
          return targetBtn.getAttribute("phx-value-id");
        }
        """,
        [is_function: true],
        fn target_id ->
          assert Enum.any?(rooms, &(&1.id == target_id))
          Repo.update_all(from(g in Game, where: g.id == ^target_id), set: [status: :archived])
        end
      )

    session =
      session
      |> evaluate(
        """
        () => {
          const header = document.querySelector("header");
          const group = document.querySelector("#flash-group");
          const targetBtn = document.querySelector('button[data-test-under-slot="true"]');

          const headerHeight = header.getBoundingClientRect().height;
          const btnDocTop = targetBtn.getBoundingClientRect().top + window.scrollY;
          const btnHeight = targetBtn.getBoundingClientRect().height;
          const desiredTopInViewport = headerHeight + Math.max(4, (64 - btnHeight) / 2);
          window.scrollTo(0, Math.round(btnDocTop - desiredTopInViewport));

          const headerRect = header.getBoundingClientRect();
          const groupRect = group.getBoundingClientRect();
          const btnRect = targetBtn.getBoundingClientRect();
          const hitEl = document.elementFromPoint(
            (btnRect.left + btnRect.right) / 2,
            (btnRect.top + btnRect.bottom) / 2
          );

          return {
            scrolledY: window.scrollY,
            slotSticksBelowHeader: Math.abs(groupRect.top - headerRect.bottom) <= 1,
            buttonBehindEmptySlot:
              btnRect.top >= groupRect.top - 1 && btnRect.bottom <= groupRect.bottom + 1,
            emptySlotClickThrough: Boolean(hitEl && targetBtn.contains(hitEl))
          };
        }
        """,
        [is_function: true],
        fn probe ->
          assert probe["scrolledY"] >= 200,
                 "expected page to scroll down at least 200px, got: #{inspect(probe)}"

          assert probe["slotSticksBelowHeader"],
                 "expected #flash-group to stick directly below header when scrolled, got: #{inspect(probe)}"

          assert probe["buttonBehindEmptySlot"],
                 "expected target room button to sit behind empty stuck slot, got: #{inspect(probe)}"

          assert probe["emptySlotClickThrough"],
                 "expected content under empty stuck slot to receive pointer events, got: #{inspect(probe)}"
        end
      )
      |> click(~s|button[data-test-under-slot="true"]|)
      |> assert_has("#flash-error", text: "Esta sala foi arquivada.")
      |> click(~s|summary[aria-label="Conta"]|)
      |> assert_has("header details[open]")
      |> evaluate(
        """
        () => {
          const header = document.querySelector("header");
          const dropdown = document.querySelector("header details > div");
          const flashError = document.querySelector("#flash-error");
          const headerRect = header.getBoundingClientRect();
          const dropdownRect = dropdown.getBoundingClientRect();
          const errorRect = flashError.getBoundingClientRect();

          const errorHit = document.elementFromPoint(
            errorRect.left + 40,
            (errorRect.top + errorRect.bottom) / 2
          );

          const overlapLeft = Math.max(dropdownRect.left, errorRect.left);
          const overlapRight = Math.min(dropdownRect.right, errorRect.right);
          const overlapTop = Math.max(dropdownRect.top, errorRect.top);
          const overlapBottom = Math.min(dropdownRect.bottom, errorRect.bottom);
          const dropdownHit = document.elementFromPoint(
            (overlapLeft + overlapRight) / 2,
            (overlapTop + overlapBottom) / 2
          );

          return {
            scrolledY: window.scrollY,
            errorBelowHeader:
              Math.abs(errorRect.top - headerRect.bottom) <= 1 &&
              errorRect.bottom <= window.innerHeight,
            errorAboveContent: Boolean(errorHit && flashError.contains(errorHit)),
            dropdownAboveError: Boolean(dropdownHit && dropdown.contains(dropdownHit))
          };
        }
        """,
        [is_function: true],
        fn probe ->
          assert probe["scrolledY"] >= 200,
                 "expected page to stay scrolled after clicking archived room, got: #{inspect(probe)}"

          assert probe["errorBelowHeader"],
                 "expected in-place #flash-error visible directly below sticky header after scroll, got: #{inspect(probe)}"

          assert probe["errorAboveContent"],
                 "expected in-place #flash-error to sit above scrolled page content, got: #{inspect(probe)}"

          assert probe["dropdownAboveError"],
                 "expected open account menu above sticky #flash-error after scroll, got: #{inspect(probe)}"
        end
      )
      |> click(~s|summary[aria-label="Conta"]|)
      |> refute_has("header details[open]")

    # Trigger a REAL WebSocket close while scrolled down and #flash-error is still
    # visible, gating socket retries and blocking the LongPoll fallback so the
    # disconnect notice renders genuinely without any attribute/style overrides.
    timeout = Config.global(:timeout)
    page_id = session.page_id

    {:ok, _} =
      Page.route(
        page_id,
        "**/live/longpoll*",
        fn route, _request ->
          {:ok, _} = Route.abort(route, error_code: "failed")
        end,
        timeout: timeout
      )

    try do
      session
      |> evaluate(
        """
        () => {
          const group = document.querySelector("#flash-group");
          const main = document.querySelector("main");
          const clientError = document.querySelector("#client-error");
          const roomButtons = Array.from(document.querySelectorAll('#rooms-list button[phx-click="join_room"]'));
          const alreadyFocused = roomButtons[6];
          alreadyFocused.focus({ preventScroll: true });

          window.__forkaSameDoc = true;

          window.__forkaBeforeDisconnect = {
            scrollY: Math.round(window.scrollY),
            groupHeight: Math.round(group.getBoundingClientRect().height),
            mainTop: Math.round(main.getBoundingClientRect().top)
          };

          const socket = window.liveSocket.socket;
          const isWebSocket = socket.conn instanceof WebSocket;
          socket.cancelFallback();
          window.__forkaRestoreReconnect = {
            timerCalc: socket.reconnectTimer.timerCalc,
            longPollFallbackMs: socket.longPollFallbackMs
          };
          socket.longPollFallbackMs = undefined;
          socket.reconnectTimer.timerCalc = () => 60000;
          socket.conn.close();

          return { isWebSocket };
        }
        """,
        [is_function: true],
        fn result ->
          assert result["isWebSocket"],
                 "expected an active WebSocket transport before disconnect, got: #{inspect(result)}"
        end
      )
      |> assert_has("[data-phx-main].phx-client-error")
      |> assert_has("#client-error", text: "Sem conexão com a internet")
      |> assert_has("#client-error", text: "Tentando reconectar")
      |> refute_has("#client-error button")
      |> click(~s|summary[aria-label="Conta"]|)
      |> assert_has("header details[open]")
      |> evaluate(
        """
        () => {
          const header = document.querySelector("header");
          const dropdown = document.querySelector("header details > div");
          const group = document.querySelector("#flash-group");
          const main = document.querySelector("main");
          const clientError = document.querySelector("#client-error");

          const headerRect = header.getBoundingClientRect();
          const dropdownRect = dropdown.getBoundingClientRect();
          const clientRect = clientError.getBoundingClientRect();
          const clientStyle = getComputedStyle(clientError);

          const clientHit = document.elementFromPoint(
            clientRect.left + 40,
            (clientRect.top + clientRect.bottom) / 2
          );

          const overlapLeft = Math.max(dropdownRect.left, clientRect.left);
          const overlapRight = Math.min(dropdownRect.right, clientRect.right);
          const overlapTop = Math.max(dropdownRect.top, clientRect.top);
          const overlapBottom = Math.min(dropdownRect.bottom, clientRect.bottom);
          const dropdownHit = document.elementFromPoint(
            (overlapLeft + overlapRight) / 2,
            (overlapTop + overlapBottom) / 2
          );

          return {
            before: window.__forkaBeforeDisconnect,
            after: {
              scrollY: Math.round(window.scrollY),
              groupHeight: Math.round(group.getBoundingClientRect().height),
              mainTop: Math.round(main.getBoundingClientRect().top)
            },
            disconnected: !window.liveSocket.isConnected(),
            hasHiddenAttr: clientError.hasAttribute("hidden"),
            hasPhxClick: clientError.hasAttribute("phx-click"),
            cursor: clientStyle.cursor,
            computedDisplay: clientStyle.display,
            clientErrorPainted: clientRect.width > 0 && clientRect.height > 0,
            clientErrorBelowHeader:
              Math.abs(clientRect.top - headerRect.bottom) <= 1 &&
              clientRect.bottom <= window.innerHeight,
            clientErrorAboveFlashAndContent: Boolean(clientHit && clientError.contains(clientHit)),
            dropdownAboveClientError: Boolean(dropdownHit && dropdown.contains(dropdownHit))
          };
        }
        """,
        [is_function: true],
        fn probe ->
          assert probe["disconnected"],
                 "expected socket to remain disconnected while gated, got: #{inspect(probe)}"

          refute probe["hasHiddenAttr"],
                 "expected #client-error not to carry HTML hidden attribute, got: #{inspect(probe)}"

          refute probe["hasPhxClick"],
                 "expected #client-error not to carry phx-click, got: #{inspect(probe)}"

          refute probe["cursor"] == "pointer",
                 "expected #client-error not to use pointer cursor, got: #{inspect(probe)}"

          assert probe["computedDisplay"] != "none" and probe["clientErrorPainted"],
                 "expected #client-error to be genuinely painted, got: #{inspect(probe)}"

          assert probe["clientErrorBelowHeader"],
                 "expected #client-error painted directly below sticky header while scrolled, got: #{inspect(probe)}"

          assert probe["clientErrorAboveFlashAndContent"],
                 "expected #client-error to paint above #flash-error and scrolled page content, got: #{inspect(probe)}"

          assert probe["dropdownAboveClientError"],
                 "expected open account menu above sticky #client-error, got: #{inspect(probe)}"

          assert probe["after"] == probe["before"],
                 "expected no layout or scroll shift when #client-error appeared over already-focused control (before: #{inspect(probe["before"])}, after: #{inspect(probe["after"])})"
        end
      )
      |> click(~s|summary[aria-label="Conta"]|)
      |> refute_has("header details[open]")
      |> click("#client-error")
      |> assert_has("#client-error", text: "Tentando reconectar")
      |> evaluate(
        """
        () => new Promise((resolve) => {
          requestAnimationFrame(() => {
            requestAnimationFrame(() => {
              const header = document.querySelector("header");
              const clientError = document.querySelector("#client-error");
              const headerRect = header.getBoundingClientRect();
              const clientRect = clientError.getBoundingClientRect();
              resolve({
                disconnected: !window.liveSocket.isConnected(),
                hasHiddenAttr: clientError.hasAttribute("hidden"),
                computedDisplay: getComputedStyle(clientError).display,
                stillBelowHeader:
                  clientRect.height > 0 && Math.abs(clientRect.top - headerRect.bottom) <= 1
              });
            });
          });
        })
        """,
        [is_function: true],
        fn probe ->
          assert probe["disconnected"],
                 "expected socket to stay disconnected after clicking #client-error, got: #{inspect(probe)}"

          refute probe["hasHiddenAttr"],
                 "expected clicking #client-error while offline not to restore hidden attribute, got: #{inspect(probe)}"

          assert probe["computedDisplay"] != "none" and probe["stillBelowHeader"],
                 "expected #client-error to remain painted below header after click, got: #{inspect(probe)}"
        end
      )
      |> evaluate(
        """
        () => {
          const socket = window.liveSocket.socket;
          const saved = window.__forkaRestoreReconnect;
          socket.reconnectTimer.timerCalc = saved.timerCalc;
          socket.longPollFallbackMs = saved.longPollFallbackMs;
          socket.reconnectTimer.reset();
          socket.reconnectTimer.scheduleTimeout();
        }
        """,
        is_function: true
      )
      |> assert_has("[data-phx-main].phx-connected")
      |> refute_has("#client-error")
      |> assert_has("#rooms-live-status", text: "20 salas")
      |> evaluate(
        """
        () => {
          const header = document.querySelector("header");
          const group = document.querySelector("#flash-group");
          const clientError = document.querySelector("#client-error");
          const buttons = Array.from(document.querySelectorAll('#rooms-list button[phx-click="join_room"]'));
          const targetBtn = buttons[6];

          const headerHeight = header.getBoundingClientRect().height;
          const btnDocTop = targetBtn.getBoundingClientRect().top + window.scrollY;
          const btnHeight = targetBtn.getBoundingClientRect().height;
          window.scrollTo(0, Math.round(btnDocTop - (headerHeight + Math.max(4, (64 - btnHeight) / 2))));

          const groupRect = group.getBoundingClientRect();
          const btnRect = targetBtn.getBoundingClientRect();
          const hitEl = document.elementFromPoint(
            (btnRect.left + btnRect.right) / 2,
            (btnRect.top + btnRect.bottom) / 2
          );
          const conn = window.liveSocket.socket.conn;

          return {
            sameDocument: window.__forkaSameDoc === true,
            reconnectedWebSocket: Boolean(conn instanceof WebSocket && conn.readyState === WebSocket.OPEN),
            clientErrorHidden:
              clientError.hasAttribute("hidden") &&
              getComputedStyle(clientError).display === "none",
            buttonBehindEmptySlot:
              btnRect.top >= groupRect.top - 1 && btnRect.bottom <= groupRect.bottom + 1,
            emptySlotClickThrough: Boolean(hitEl && targetBtn.contains(hitEl))
          };
        }
        """,
        [is_function: true],
        fn probe ->
          assert probe["sameDocument"],
                 "expected genuine LiveView rejoin in the same document, got: #{inspect(probe)}"

          assert probe["reconnectedWebSocket"],
                 "expected rejoined transport to be an open WebSocket, got: #{inspect(probe)}"

          assert probe["clientErrorHidden"],
                 "expected #client-error to be hidden after rejoin, got: #{inspect(probe)}"

          assert probe["buttonBehindEmptySlot"] and probe["emptySlotClickThrough"],
                 "expected empty stuck slot to pass clicks through after rejoin, got: #{inspect(probe)}"
        end
      )
    after
      {:ok, _} = Page.unroute_all(page_id, timeout: timeout)
    end
  end

  @tag browser_context_opts: [viewport: %{width: 390, height: 844}, is_mobile: true]
  test "AC-02: mobile (390x844) account menu opens while welcome flash shows in reserved slot with no overlap and zero layout shift on dismiss",
       %{conn: conn} do
    player = insert(:player, username: "bruno")

    conn
    |> log_in(player)
    |> evaluate("window.innerWidth", &assert(&1 == 390))
    |> assert_has("#flash-info", text: "Bem-vindo de volta!")
    |> click(~s|summary[aria-label="Conta"]|)
    |> assert_has("header details[open]")
    |> assert_has("header details", text: "Minha conta")
    |> assert_has("header details", text: "Sair")
    |> evaluate(
      """
      () => {
        const header = document.querySelector("header");
        const dropdown = document.querySelector("header details > div");
        const group = document.querySelector("#flash-group");
        const flash = document.querySelector("#flash-info");
        const main = document.querySelector("main");
        const heading = document.querySelector("main h1");

        const headerRect = header.getBoundingClientRect();
        const dropdownRect = dropdown.getBoundingClientRect();
        const groupRect = group.getBoundingClientRect();
        const flashRect = flash.getBoundingClientRect();
        const mainRect = main.getBoundingClientRect();
        const headingRect = heading.getBoundingClientRect();

        window.__forkaMobileBeforeDismiss = {
          groupHeight: Math.round(groupRect.height),
          mainTop: Math.round(mainRect.top),
          headingTop: Math.round(headingRect.top)
        };

        const overlapLeft = Math.max(dropdownRect.left, flashRect.left);
        const overlapRight = Math.min(dropdownRect.right, flashRect.right);
        const overlapTop = Math.max(dropdownRect.top, flashRect.top);
        const overlapBottom = Math.min(dropdownRect.bottom, flashRect.bottom);
        const topElAtDropdown = document.elementFromPoint(
          (overlapLeft + overlapRight) / 2,
          (overlapTop + overlapBottom) / 2
        );

        return {
          noHorizontalOverflow: document.documentElement.scrollWidth <= window.innerWidth,
          flashBelowHeader: Math.abs(flashRect.top - headerRect.bottom) <= 1,
          flashFitsSlot: Math.round(flashRect.height) === Math.round(groupRect.height),
          flashAboveMain: flashRect.bottom <= mainRect.top + 1,
          flashAboveHeading: flashRect.bottom <= headingRect.top + 1,
          dropdownOverlapsFlash: overlapRight > overlapLeft && overlapBottom > overlapTop,
          dropdownAboveFlash: Boolean(topElAtDropdown && dropdown.contains(topElAtDropdown))
        };
      }
      """,
      [is_function: true],
      fn layout ->
        assert layout["noHorizontalOverflow"],
               "expected no horizontal overflow at 390px, got: #{inspect(layout)}"

        assert layout["flashBelowHeader"],
               "expected #flash-info directly below header on mobile, got: #{inspect(layout)}"

        assert layout["flashFitsSlot"],
               "expected #flash-info to fit inside #flash-group slot on mobile, got: #{inspect(layout)}"

        assert layout["flashAboveMain"],
               "expected #flash-info not to overlap main on mobile, got: #{inspect(layout)}"

        assert layout["flashAboveHeading"],
               "expected #flash-info not to overlap page heading on mobile, got: #{inspect(layout)}"

        assert layout["dropdownOverlapsFlash"],
               "expected open dropdown to intersect banner on mobile, got: #{inspect(layout)}"

        assert layout["dropdownAboveFlash"],
               "expected open dropdown above banner on mobile, got: #{inspect(layout)}"
      end
    )
    |> click(~s|summary[aria-label="Conta"]|)
    |> refute_has("header details[open]")
    |> click(~s|#flash-info button[aria-label="fechar"]|)
    |> refute_has("#flash-info")
    |> evaluate(
      """
      () => {
        const group = document.querySelector("#flash-group");
        const main = document.querySelector("main");
        const heading = document.querySelector("main h1");
        return {
          before: window.__forkaMobileBeforeDismiss,
          after: {
            groupHeight: Math.round(group.getBoundingClientRect().height),
            mainTop: Math.round(main.getBoundingClientRect().top),
            headingTop: Math.round(heading.getBoundingClientRect().top)
          }
        };
      }
      """,
      [is_function: true],
      fn %{
           "before" => before_dismiss,
           "after" => after_dismiss
         } ->
        assert after_dismiss["groupHeight"] == 96,
               "expected reserved mobile slot height 96px after dismiss, got: #{inspect(after_dismiss)}"

        assert after_dismiss == before_dismiss,
               "expected zero layout shift on mobile after dismiss (before: #{inspect(before_dismiss)}, after: #{inspect(after_dismiss)})"
      end
    )
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "EDGE-03: longest flash message at 320px stays strictly inside the reserved slot without spilling onto content or shifting it",
       %{conn: conn} do
    conn
    |> visit(~p"/admin/confirm")
    |> assert_has("[data-phx-main].phx-connected")
    |> evaluate("window.innerWidth", &assert(&1 == 320))
    |> type(~s|input[name="admin[email]"]|, "nobody@example.com")
    |> click_button("Resend confirmation instructions")
    |> assert_path(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#rooms-live-status", text: "Ao vivo")
    |> assert_has(
      "#flash-info",
      text:
        "If your email is in our system and it has not been confirmed yet, you will receive an email with instructions shortly."
    )
    |> evaluate(
      """
      () => {
        const header = document.querySelector("header");
        const group = document.querySelector("#flash-group");
        const flash = document.querySelector("#flash-info");
        const closeBtn = document.querySelector('#flash-info button[aria-label="fechar"]');
        const main = document.querySelector("main");
        const heading = document.querySelector("main h1");

        const headerRect = header.getBoundingClientRect();
        const groupRect = group.getBoundingClientRect();
        const flashRect = flash.getBoundingClientRect();
        const closeRect = closeBtn.getBoundingClientRect();
        const mainRect = main.getBoundingClientRect();
        const headingRect = heading.getBoundingClientRect();

        window.__forka320BeforeDismiss = {
          groupHeight: Math.round(groupRect.height),
          mainTop: Math.round(mainRect.top),
          headingTop: Math.round(headingRect.top)
        };

        const paragraph = flash.querySelector("p");
        const range = document.createRange();
        range.selectNodeContents(paragraph);
        const rectsBefore = Array.from(range.getClientRects());
        const lastLineBefore = rectsBefore[rectsBefore.length - 1];
        const fitsInitially =
          Boolean(lastLineBefore) &&
          lastLineBefore.top >= flashRect.top - 1 &&
          lastLineBefore.bottom <= flashRect.bottom + 1;

        const overflowY = getComputedStyle(flash).overflowY;
        const maxScrollTop = flash.scrollHeight - flash.clientHeight;
        let lastLineScrollableIntoView = fitsInitially;

        if (!fitsInitially && maxScrollTop > 0 && (overflowY === "auto" || overflowY === "scroll")) {
          flash.scrollTop = maxScrollTop;
          const rectsAfter = Array.from(range.getClientRects());
          const lastLineAfter = rectsAfter[rectsAfter.length - 1];
          lastLineScrollableIntoView =
            flash.scrollTop > 0 &&
            Boolean(lastLineAfter) &&
            lastLineAfter.top >= flashRect.top - 1 &&
            lastLineAfter.bottom <= flashRect.bottom + 1;
          flash.scrollTop = 0;
        }

        return {
          noBannerHorizontalOverflow: flash.scrollWidth <= flash.clientWidth,
          flashBelowHeader: Math.abs(flashRect.top - headerRect.bottom) <= 1,
          flashBoundedToSlot:
            flashRect.top >= groupRect.top - 1 && flashRect.bottom <= groupRect.bottom + 1,
          flashAboveMain: flashRect.bottom <= mainRect.top + 1,
          flashAboveHeading: flashRect.bottom <= headingRect.top + 1,
          closeButtonInsideBanner:
            closeRect.top >= flashRect.top - 1 && closeRect.bottom <= flashRect.bottom + 1,
          lastLineScrollableIntoView
        };
      }
      """,
      [is_function: true],
      fn layout ->
        assert layout["noBannerHorizontalOverflow"],
               "expected no horizontal overflow inside banner at 320px, got: #{inspect(layout)}"

        assert layout["flashBelowHeader"],
               "expected #flash-info directly below header at 320px, got: #{inspect(layout)}"

        assert layout["flashBoundedToSlot"],
               "expected #flash-info not to spill past #flash-group slot at 320px, got: #{inspect(layout)}"

        assert layout["flashAboveMain"],
               "expected #flash-info not to overlap main at 320px, got: #{inspect(layout)}"

        assert layout["flashAboveHeading"],
               "expected #flash-info not to overlap page heading at 320px, got: #{inspect(layout)}"

        assert layout["closeButtonInsideBanner"],
               "expected close button visible inside banner at 320px, got: #{inspect(layout)}"

        assert layout["lastLineScrollableIntoView"],
               "expected last line of long notice at 320px to fit or scroll into visible slot, got: #{inspect(layout)}"
      end
    )
    |> click(~s|#flash-info button[aria-label="fechar"]|)
    |> refute_has("#flash-info")
    |> evaluate(
      """
      () => {
        const group = document.querySelector("#flash-group");
        const main = document.querySelector("main");
        const heading = document.querySelector("main h1");
        return {
          before: window.__forka320BeforeDismiss,
          after: {
            groupHeight: Math.round(group.getBoundingClientRect().height),
            mainTop: Math.round(main.getBoundingClientRect().top),
            headingTop: Math.round(heading.getBoundingClientRect().top)
          }
        };
      }
      """,
      [is_function: true],
      fn %{
           "before" => before_dismiss,
           "after" => after_dismiss
         } ->
        assert after_dismiss["groupHeight"] == 96,
               "expected reserved 320px slot height 96px after dismiss, got: #{inspect(after_dismiss)}"

        assert after_dismiss == before_dismiss,
               "expected zero layout shift at 320px after dismiss (before: #{inspect(before_dismiss)}, after: #{inspect(after_dismiss)})"
      end
    )
  end

  test "EDGE-04: headerless /admin/log_in sticks banner at top with no gap when scrolled and keeps empty slot click-through",
       %{conn: conn} do
    conn
    |> visit(~p"/admin/log_in")
    |> assert_has("[data-phx-main].phx-connected")
    |> type(~s|input[name="admin[email]"]|, "nobody@example.com")
    |> type(~s|input[name="admin[password]"]|, "WrongPassword1!456")
    |> click_button("Log in")
    |> assert_path(~p"/admin/log_in")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#flash-error", text: "Invalid email or password")
    |> evaluate(
      """
      () => {
        const main = document.querySelector("main");
        const group = document.querySelector("#flash-group");
        const flashError = document.querySelector("#flash-error");

        main.style.minHeight = "2000px";
        window.scrollTo(0, 400);

        const groupRect = group.getBoundingClientRect();
        const errorRect = flashError.getBoundingClientRect();
        const errorHit = document.elementFromPoint(
          errorRect.left + 40,
          (errorRect.top + errorRect.bottom) / 2
        );

        return {
          hasPlayerHeader: Boolean(document.querySelector("header[data-player-header]")),
          scrolledY: window.scrollY,
          groupAtTop: Math.abs(groupRect.top) <= 1,
          errorAtTop: Math.abs(errorRect.top) <= 1,
          errorAboveContent: Boolean(errorHit && flashError.contains(errorHit))
        };
      }
      """,
      [is_function: true],
      fn probe ->
        refute probe["hasPlayerHeader"],
               "expected /admin/log_in not to render player header, got: #{inspect(probe)}"

        assert probe["scrolledY"] >= 300,
               "expected /admin/log_in to scroll down, got: #{inspect(probe)}"

        assert probe["groupAtTop"],
               "expected #flash-group to stick at top: 0 with no gap on /admin/log_in, got: #{inspect(probe)}"

        assert probe["errorAtTop"],
               "expected #flash-error to stick at top: 0 with no gap on /admin/log_in, got: #{inspect(probe)}"

        assert probe["errorAboveContent"],
               "expected #flash-error to paint over scrolled content, got: #{inspect(probe)}"
      end
    )
    |> click(~s|#flash-error button[aria-label="close"]|)
    |> refute_has("#flash-error")
    |> evaluate(
      """
      () => {
        const main = document.querySelector("main");
        main.style.minHeight = "2000px";
        const submitBtn = document.querySelector("main form button");
        const btnDocTop = submitBtn.getBoundingClientRect().top + window.scrollY;
        window.scrollTo(0, Math.max(0, Math.round(btnDocTop - 10)));

        const group = document.querySelector("#flash-group");
        const groupRect = group.getBoundingClientRect();
        const btnRect = submitBtn.getBoundingClientRect();
        const hitEl = document.elementFromPoint(
          (btnRect.left + btnRect.right) / 2,
          (btnRect.top + btnRect.bottom) / 2
        );

        return {
          scrolledY: window.scrollY,
          buttonBehindEmptySlot:
            btnRect.top >= groupRect.top - 1 && btnRect.bottom <= groupRect.bottom + 1,
          emptySlotClickThrough: Boolean(hitEl && submitBtn.contains(hitEl))
        };
      }
      """,
      [is_function: true],
      fn probe ->
        assert probe["scrolledY"] > 0,
               "expected /admin/log_in to be scrolled, got: #{inspect(probe)}"

        assert probe["buttonBehindEmptySlot"],
               "expected submit button to sit behind empty stuck slot, got: #{inspect(probe)}"

        assert probe["emptySlotClickThrough"],
               "expected content under empty stuck slot on /admin/log_in to be clickable, got: #{inspect(probe)}"
      end
    )
  end

  test "EDGE-05: desktop Tab and Shift+Tab reveal newly keyboard-focused controls below a sticky flash banner",
       %{conn: conn} do
    assert_keyboard_focus_clears_sticky_banner(conn, forward_start: 5, reverse_start: 9)
  end

  @tag browser_context_opts: [viewport: %{width: 390, height: 844}, is_mobile: true]
  test "EDGE-06: mobile (390x844) Tab and Shift+Tab reveal newly keyboard-focused controls below a sticky flash banner",
       %{conn: conn} do
    assert_keyboard_focus_clears_sticky_banner(conn, forward_start: 5, reverse_start: 7)
  end

  test "EDGE-07: scrolled in-place dismiss and server error geometry", %{conn: conn} do
    test_pid = self()
    handler_id = {__MODULE__, :edge_07, make_ref()}

    :ok =
      :telemetry.attach(
        handler_id,
        [:phoenix, :live_view, :mount, :stop],
        fn _event, _measurements, %{socket: socket}, owner ->
          if socket.view == ForkaWeb.RoomDirectoryLive and is_pid(socket.transport_pid) do
            send(owner, {:lv_mounted, socket.id, self()})
          end
        end,
        test_pid
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    host = insert(:player, username: "anfitriao")

    rooms =
      for i <- 1..21 do
        name = "Sala #{String.pad_leading(Integer.to_string(i), 2, "0")}"
        insert(:game, owner: host, name: name, status: :lobby)
      end

    player = insert(:player, username: "lia")

    session =
      conn
      |> log_in(player)
      |> assert_has("#rooms-live-status", text: "21 salas")
      |> assert_has("#flash-info", text: "Bem-vindo de volta!")
      |> click(~s|#flash-info button[aria-label="fechar"]|)
      |> refute_has("#flash-info")

    state = :ets.new(:edge_07_state, [:set, :private])

    try do
      session =
        evaluate(
          session,
          """
          () => {
            window.__forkaSameDoc = true;
            const buttons = Array.from(document.querySelectorAll('#rooms-list button[phx-click="join_room"]'));
            const targetBtn = buttons[6];
            targetBtn.setAttribute("data-test-under-slot", "true");
            return {
              viewId: window.liveSocket.main.id,
              roomId: targetBtn.getAttribute("phx-value-id")
            };
          }
          """,
          [is_function: true],
          fn %{"viewId" => view_id, "roomId" => target_id} ->
            assert_receive {:lv_mounted, ^view_id, lv_pid}, 2_000
            assert Process.alive?(lv_pid)
            assert Enum.any?(rooms, &(&1.id == target_id))
            :ets.insert(state, {:view_id, view_id})
            :ets.insert(state, {:lv_pid, lv_pid})
            Repo.update_all(from(g in Game, where: g.id == ^target_id), set: [status: :archived])
          end
        )

      [{:view_id, view_id}] = :ets.lookup(state, :view_id)
      [{:lv_pid, lv_pid}] = :ets.lookup(state, :lv_pid)

      session =
        session
        |> evaluate(
          """
          () => {
            const header = document.querySelector("header");
            const targetBtn = document.querySelector('button[data-test-under-slot="true"]');
            const headerHeight = header.getBoundingClientRect().height;
            const btnDocTop = targetBtn.getBoundingClientRect().top + window.scrollY;
            const btnHeight = targetBtn.getBoundingClientRect().height;
            window.scrollTo(0, Math.round(btnDocTop - (headerHeight + Math.max(4, (64 - btnHeight) / 2))));
            window.__forkaScrollBeforeDismiss = Math.round(window.scrollY);
            return { scrolledY: window.scrollY };
          }
          """,
          [is_function: true],
          fn probe ->
            assert probe["scrolledY"] >= 200,
                   "expected scrolled directory before clicking archived room, got: #{inspect(probe)}"
          end
        )
        |> click(~s|button[data-test-under-slot="true"]|)
        |> assert_has("#flash-error", text: "Esta sala foi arquivada.")
        |> click(~s|#flash-error button[aria-label="fechar"]|)
        |> evaluate(
          """
          () => new Promise((resolve) => {
            const deadline = Date.now() + 1500;
            const check = () => {
              const el = document.querySelector("#flash-error");
              if (!el) {
                resolve({
                  removedFromDom: true,
                  sameDoc: window.__forkaSameDoc === true,
                  path: window.location.pathname,
                  scrollBefore: window.__forkaScrollBeforeDismiss,
                  scrollAfter: Math.round(window.scrollY),
                  viewId: window.liveSocket.main.id
                });
              } else if (Date.now() >= deadline) {
                resolve({
                  removedFromDom: false,
                  display: getComputedStyle(el).display,
                  sameDoc: window.__forkaSameDoc === true,
                  path: window.location.pathname,
                  scrollBefore: window.__forkaScrollBeforeDismiss,
                  scrollAfter: Math.round(window.scrollY),
                  viewId: window.liveSocket.main.id
                });
              } else {
                setTimeout(check, 25);
              }
            };
            check();
          })
          """,
          [is_function: true],
          fn probe ->
            assert probe["removedFromDom"],
                   "expected server lv:clear-flash patch to remove #flash-error from DOM, got: #{inspect(probe)}"

            assert probe["sameDoc"]
            assert probe["path"] == "/"
            assert probe["viewId"] == view_id
            assert abs(probe["scrollAfter"] - probe["scrollBefore"]) <= 2
            assert Process.alive?(lv_pid)
            refute_receive {:lv_mounted, ^view_id, _}, 50
          end
        )

      # Part 2: terminate only this page's RoomDirectoryLive channel while scrolled
      # and verify #server-error geometry, hit-testing, persistence, and rejoin.
      try do
        session
        |> evaluate(
          """
          () => {
            const header = document.querySelector("header");
            const buttons = Array.from(document.querySelectorAll('#rooms-list button[phx-click="join_room"]'));
            const behindBtn = buttons[6];
            behindBtn.setAttribute("data-test-behind-server", "true");

            const headerHeight = header.getBoundingClientRect().height;
            const btnDocTop = behindBtn.getBoundingClientRect().top + window.scrollY;
            const btnHeight = behindBtn.getBoundingClientRect().height;
            window.scrollTo(0, Math.round(btnDocTop - (headerHeight + Math.max(4, (64 - btnHeight) / 2))));

            const chan = window.liveSocket.main.channel;
            window.__forkaOriginalWs = window.liveSocket.socket.conn;
            window.__forkaRestoreChannelRetry = chan.rejoinTimer.timerCalc;
            chan.rejoinTimer.timerCalc = () => 60000;

            return {
              scrolledY: window.scrollY,
              isWebSocket: window.__forkaOriginalWs instanceof WebSocket
            };
          }
          """,
          [is_function: true],
          fn probe ->
            assert probe["scrolledY"] >= 200
            assert probe["isWebSocket"]
            Process.exit(lv_pid, :kill)
          end
        )
        |> assert_has("[data-phx-main].phx-server-error")
        |> assert_has("#server-error", text: "Algo deu errado!")
        |> assert_has("#server-error", text: "Aguarde enquanto restabelecemos a conexão")
        |> refute_has("#server-error button")
        |> refute_has("#client-error")
        |> evaluate(
          """
          () => {
            const mainView = document.querySelector("[data-phx-main]");
            const header = document.querySelector("header");
            const group = document.querySelector("#flash-group");
            const serverError = document.querySelector("#server-error");
            const clientError = document.querySelector("#client-error");
            const behindBtn = document.querySelector('button[data-test-behind-server="true"]');

            const headerRect = header.getBoundingClientRect();
            const groupRect = group.getBoundingClientRect();
            const serverRect = serverError.getBoundingClientRect();
            const btnRect = behindBtn.getBoundingClientRect();
            const btnHit = document.elementFromPoint(
              (btnRect.left + btnRect.right) / 2,
              (btnRect.top + btnRect.bottom) / 2
            );
            const conn = window.liveSocket.socket.conn;

            return {
              sameOpenWebSocket:
                conn === window.__forkaOriginalWs &&
                conn instanceof WebSocket &&
                conn.readyState === WebSocket.OPEN,
              hasServerErrorClass:
                mainView.classList.contains("phx-server-error") &&
                !mainView.classList.contains("phx-client-error"),
              scrolledY: window.scrollY,
              serverPainted:
                !serverError.hasAttribute("hidden") &&
                getComputedStyle(serverError).display !== "none" &&
                serverRect.width > 0 &&
                serverRect.height > 0,
              serverBelowHeader:
                Math.abs(serverRect.top - headerRect.bottom) <= 1 &&
                serverRect.bottom <= window.innerHeight,
              serverContainedInSlot:
                serverRect.top >= groupRect.top - 1 && serverRect.bottom <= groupRect.bottom + 1,
              buttonBehindSlot:
                btnRect.top >= groupRect.top - 1 && btnRect.bottom <= groupRect.bottom + 1,
              serverCoversButton: Boolean(btnHit && serverError.contains(btnHit)),
              clientHidden: getComputedStyle(clientError).display === "none"
            };
          }
          """,
          [is_function: true],
          fn probe ->
            assert probe["sameOpenWebSocket"],
                   "expected server channel exit to keep the same open WebSocket, got: #{inspect(probe)}"

            assert probe["hasServerErrorClass"],
                   "expected .phx-server-error on live root, got: #{inspect(probe)}"

            assert probe["scrolledY"] >= 200

            assert probe["serverPainted"],
                   "expected painted #server-error, got: #{inspect(probe)}"

            assert probe["serverBelowHeader"],
                   "expected #server-error directly below sticky header while scrolled, got: #{inspect(probe)}"

            assert probe["serverContainedInSlot"],
                   "expected #server-error contained in #flash-group slot, got: #{inspect(probe)}"

            assert probe["buttonBehindSlot"] and probe["serverCoversButton"],
                   "expected #server-error to intercept hit-test over scrolled room button, got: #{inspect(probe)}"

            assert probe["clientHidden"]
          end
        )
        |> click("#server-error")
        |> assert_has("#server-error", text: "Aguarde enquanto restabelecemos a conexão")
        |> evaluate(
          """
          () => {
            const chan = window.liveSocket.main.channel;
            chan.rejoinTimer.timerCalc = window.__forkaRestoreChannelRetry;
            chan.rejoinTimer.reset();
            chan.rejoinTimer.scheduleTimeout();
          }
          """,
          is_function: true
        )
        |> assert_has("[data-phx-main].phx-connected")
        |> refute_has("#server-error")
        |> evaluate(
          """
          () => {
            const serverError = document.querySelector("#server-error");
            const clientError = document.querySelector("#client-error");
            const serverRect = serverError.getBoundingClientRect();
            const clientRect = clientError.getBoundingClientRect();
            return {
              sameDoc: window.__forkaSameDoc === true,
              serverHidden:
                serverError.hasAttribute("hidden") &&
                getComputedStyle(serverError).display === "none" &&
                serverRect.width === 0 &&
                serverRect.height === 0,
              clientHidden:
                clientError.hasAttribute("hidden") &&
                getComputedStyle(clientError).display === "none" &&
                clientRect.width === 0 &&
                clientRect.height === 0
            };
          }
          """,
          [is_function: true],
          fn probe ->
            assert probe["sameDoc"]
            assert probe["serverHidden"]
            assert probe["clientHidden"]
            assert_receive {:lv_mounted, ^view_id, new_pid}, 2_000
            assert new_pid != lv_pid
          end
        )
      after
        evaluate(
          session,
          """
          () => {
            const chan = window.liveSocket?.main?.channel;
            if (chan && window.__forkaRestoreChannelRetry) {
              chan.rejoinTimer.timerCalc = window.__forkaRestoreChannelRetry;
            }
          }
          """,
          is_function: true
        )
      end
    after
      :ets.delete(state)
    end
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 390}]
  test "EDGE-08: headerless client notice top and 320px pointer focus", %{conn: conn} do
    session =
      conn
      |> visit(~p"/admin/log_in")
      |> assert_has("[data-phx-main].phx-connected")
      |> evaluate("window.innerWidth", &assert(&1 == 320))

    timeout = Config.global(:timeout)
    page_id = session.page_id

    {:ok, _} =
      Page.route(
        page_id,
        "**/live/longpoll*",
        fn route, _request ->
          {:ok, _} = Route.abort(route, error_code: "failed")
        end,
        timeout: timeout
      )

    try do
      session =
        session
        |> evaluate(
          """
          () => {
            document.querySelector("main").style.minHeight = "2000px";
            window.scrollTo(0, 200);

            const socket = window.liveSocket.socket;
            socket.cancelFallback();
            socket.longPollFallbackMs = undefined;
            socket.reconnectTimer.timerCalc = () => 60000;
            socket.conn.close();
          }
          """,
          is_function: true
        )
        |> assert_has("[data-phx-main].phx-client-error")
        |> assert_has("#client-error", text: "We can't find the internet")
        |> evaluate(
          """
          () => {
            const group = document.querySelector("#flash-group");
            const clientError = document.querySelector("#client-error");
            const groupRect = group.getBoundingClientRect();
            const clientRect = clientError.getBoundingClientRect();
            const hit = document.elementFromPoint(
              clientRect.left + 40,
              (clientRect.top + clientRect.bottom) / 2
            );

            return {
              hasPlayerHeader: Boolean(document.querySelector("header[data-player-header]")),
              scrolledY: window.scrollY,
              clientPainted:
                !clientError.hasAttribute("hidden") &&
                getComputedStyle(clientError).display !== "none" &&
                clientRect.width > 0 &&
                clientRect.height > 0,
              groupAtTop: Math.abs(groupRect.top) <= 1,
              clientAtTop: Math.abs(clientRect.top) <= 1,
              clientHit: Boolean(hit && clientError.contains(hit))
            };
          }
          """,
          [is_function: true],
          fn probe ->
            refute probe["hasPlayerHeader"]
            assert probe["scrolledY"] >= 150

            assert probe["clientPainted"],
                   "expected visible #client-error, got: #{inspect(probe)}"

            assert probe["groupAtTop"],
                   "expected #flash-group at y=0 on headerless page, got: #{inspect(probe)}"

            assert probe["clientAtTop"],
                   "expected #client-error at y=0 on headerless page, got: #{inspect(probe)}"

            assert probe["clientHit"]
          end
        )
        |> evaluate(
          """
          () => {
            const input = document.querySelector('input[name="admin[email]"]');
            const banner = document.querySelector("#client-error").getBoundingClientRect();
            const targetScroll = Math.round(input.getBoundingClientRect().top + window.scrollY - banner.bottom + 10);
            window.scrollTo({ top: targetScroll, behavior: "instant" });

            const rect = input.getBoundingClientRect();
            const point = {
              x: Math.round(rect.left + rect.width / 2),
              y: Math.round(rect.bottom - 5)
            };
            window.__forkaPointerPoint = point;
            window.__forkaScrollBeforeClick = Math.round(window.scrollY);

            return {
              scrolledY: window.__forkaScrollBeforeClick,
              topCoveredByBanner: rect.top < banner.bottom,
              lowerPartExposed: rect.bottom > banner.bottom + 6,
              pointHitsInput: document.elementFromPoint(point.x, point.y) === input,
              point
            };
          }
          """,
          [is_function: true],
          fn probe ->
            assert probe["scrolledY"] > 0

            assert probe["topCoveredByBanner"],
                   "expected email input top covered by banner, got: #{inspect(probe)}"

            assert probe["lowerPartExposed"]

            assert probe["pointHitsInput"],
                   "expected click point to hit exposed lower part of email input, got: #{inspect(probe)}"
          end
        )

      session
      |> evaluate(
        "() => window.__forkaPointerPoint",
        [is_function: true],
        fn %{"x" => x, "y" => y} ->
          {:ok, _} = Page.mouse_move(page_id, x: x, y: y, timeout: timeout)
          {:ok, _} = Page.mouse_down(page_id, timeout: timeout)
          {:ok, _} = Page.mouse_up(page_id, timeout: timeout)
        end
      )
      |> evaluate(
        """
        () => new Promise((resolve) => {
          requestAnimationFrame(() => {
            requestAnimationFrame(() => {
              const active = document.activeElement;
              resolve({
                scrollBefore: window.__forkaScrollBeforeClick,
                scrollAfter: Math.round(window.scrollY),
                focusedName: active ? active.getAttribute("name") : null,
                focusVisible: Boolean(active && active.matches(":focus-visible"))
              });
            });
          });
        })
        """,
        [is_function: true],
        fn probe ->
          assert probe["focusedName"] == "admin[email]",
                 "expected email input to be focused after pointer click, got: #{inspect(probe)}"

          assert probe["focusVisible"],
                 "expected Chromium text input pointer focus to match :focus-visible, got: #{inspect(probe)}"

          assert probe["scrollAfter"] == probe["scrollBefore"],
                 "expected pointer click on email input not to scroll viewport, got: #{inspect(probe)}"
        end
      )
    after
      {:ok, _} = Page.unroute_all(page_id, timeout: timeout)
    end
  end

  test "EDGE-09: delayed frames on client rejoin", %{conn: conn} do
    player = insert(:player, username: "lia")

    session =
      conn
      |> log_in(player)
      |> click(~s|#flash-info button[aria-label="fechar"]|)
      |> refute_has("#flash-info")

    timeout = Config.global(:timeout)
    page_id = session.page_id

    {:ok, _} =
      Page.route(
        page_id,
        "**/live/longpoll*",
        fn route, _request ->
          {:ok, _} = Route.abort(route, error_code: "failed")
        end,
        timeout: timeout
      )

    try do
      session
      |> evaluate(
        """
        () => {
          window.__forkaSameDoc = true;
          window.__forkaDisconnectedRan = false;

          const liveSocket = window.liveSocket;
          const socket = liveSocket.socket;
          socket.cancelFallback();

          const origRAF = window.requestAnimationFrame.bind(window);
          const origExecJS = liveSocket.execJS.bind(liveSocket);
          const savedTimerCalc = socket.reconnectTimer.timerCalc;
          const savedFallback = socket.longPollFallbackMs;
          const held = [];

          window.__forkaRestoreRace = () => {
            window.requestAnimationFrame = origRAF;
            liveSocket.execJS = origExecJS;
            socket.reconnectTimer.timerCalc = savedTimerCalc;
            socket.longPollFallbackMs = savedFallback;
          };

          window.__forkaReleaseFrames = () => {
            window.requestAnimationFrame = origRAF;
            liveSocket.execJS = origExecJS;
            const batch = held.splice(0, held.length);
            return Promise.all(
              batch.map(
                (cb) =>
                  new Promise((resolve) => {
                    origRAF((ts) => {
                      try {
                        cb(ts);
                      } finally {
                        resolve();
                      }
                    });
                  })
              )
            ).then(
              () =>
                new Promise((resolve) => {
                  origRAF(() => origRAF(() => setTimeout(resolve, 250)));
                })
            );
          };

          window.requestAnimationFrame = (cb) => {
            held.push(cb);
            return held.length;
          };

          liveSocket.execJS = (el, encodedJS, eventType) => {
            const res = origExecJS(el, encodedJS, eventType);
            if (
              !window.__forkaDisconnectedRan &&
              el &&
              el.id === "client-error" &&
              encodedJS === el.getAttribute("phx-disconnected")
            ) {
              window.__forkaDisconnectedRan = true;
              socket.reconnectTimer.timerCalc = () => 250;
              socket.reconnectTimer.reset();
              socket.reconnectTimer.scheduleTimeout();
            }
            return res;
          };

          socket.longPollFallbackMs = undefined;
          socket.reconnectTimer.timerCalc = () => 60000;
          socket.conn.close();
        }
        """,
        is_function: true
      )
      |> assert_has("[data-phx-main].phx-client-error")
      |> assert_has("[data-phx-main].phx-connected")
      |> evaluate(
        """
        () =>
          window.__forkaReleaseFrames().then(() => {
            const mainView = document.querySelector("[data-phx-main]");
            const clientError = document.querySelector("#client-error");
            const serverError = document.querySelector("#server-error");
            const clientRect = clientError.getBoundingClientRect();
            const serverRect = serverError.getBoundingClientRect();
            const conn = window.liveSocket.socket.conn;

            return {
              disconnectedRan: window.__forkaDisconnectedRan,
              sameDoc: window.__forkaSameDoc === true,
              liveConnected:
                mainView.classList.contains("phx-connected") &&
                !mainView.classList.contains("phx-client-error") &&
                !mainView.classList.contains("phx-server-error"),
              wsOpen: Boolean(conn instanceof WebSocket && conn.readyState === WebSocket.OPEN),
              clientHidden:
                clientError.hasAttribute("hidden") &&
                getComputedStyle(clientError).display === "none" &&
                clientRect.width === 0 &&
                clientRect.height === 0,
              serverHidden:
                serverError.hasAttribute("hidden") &&
                getComputedStyle(serverError).display === "none" &&
                serverRect.width === 0 &&
                serverRect.height === 0
            };
          })
        """,
        [is_function: true],
        fn probe ->
          assert probe["disconnectedRan"],
                 "expected client-error phx-disconnected binding to run before rejoin, got: #{inspect(probe)}"

          assert probe["sameDoc"]
          assert probe["liveConnected"]
          assert probe["wsOpen"]

          assert probe["clientHidden"],
                 "expected #client-error hidden after releasing delayed frames on rejoin, got: #{inspect(probe)}"

          assert probe["serverHidden"],
                 "expected #server-error hidden after releasing delayed frames on rejoin, got: #{inspect(probe)}"
        end
      )
    after
      evaluate(session, "() => { if (window.__forkaRestoreRace) window.__forkaRestoreRace(); }",
        is_function: true
      )

      {:ok, _} = Page.unroute_all(page_id, timeout: timeout)
    end
  end

  test "EDGE-10: delayed frames on server rejoin", %{conn: conn} do
    test_pid = self()
    handler_id = {__MODULE__, :edge_10, make_ref()}

    :ok =
      :telemetry.attach(
        handler_id,
        [:phoenix, :live_view, :mount, :stop],
        fn _event, _measurements, %{socket: socket}, owner ->
          if socket.view == ForkaWeb.RoomDirectoryLive and is_pid(socket.transport_pid) do
            send(owner, {:lv_mounted, socket.id, self()})
          end
        end,
        test_pid
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    player = insert(:player, username: "lia")

    session =
      conn
      |> log_in(player)
      |> click(~s|#flash-info button[aria-label="fechar"]|)
      |> refute_has("#flash-info")

    try do
      session
      |> evaluate(
        """
        () => {
          window.__forkaSameDoc = true;
          window.__forkaServerDisconnectedRan = false;

          const liveSocket = window.liveSocket;
          const view = liveSocket.main;
          const chan = view.channel;

          const origRAF = window.requestAnimationFrame.bind(window);
          const origExecJS = liveSocket.execJS.bind(liveSocket);
          const savedChannelRetry = chan.rejoinTimer.timerCalc;
          const held = [];

          window.__forkaRestoreServerRace = () => {
            window.requestAnimationFrame = origRAF;
            liveSocket.execJS = origExecJS;
            chan.rejoinTimer.timerCalc = savedChannelRetry;
          };

          window.__forkaReleaseServerFrames = () => {
            window.requestAnimationFrame = origRAF;
            liveSocket.execJS = origExecJS;
            const batch = held.splice(0, held.length);
            return Promise.all(
              batch.map(
                (cb) =>
                  new Promise((resolve) => {
                    origRAF((ts) => {
                      try {
                        cb(ts);
                      } finally {
                        resolve();
                      }
                    });
                  })
              )
            ).then(
              () =>
                new Promise((resolve) => {
                  origRAF(() => origRAF(() => setTimeout(resolve, 250)));
                })
            );
          };

          window.requestAnimationFrame = (cb) => {
            held.push(cb);
            return held.length;
          };

          liveSocket.execJS = (el, encodedJS, eventType) => {
            const res = origExecJS(el, encodedJS, eventType);
            if (
              !window.__forkaServerDisconnectedRan &&
              el &&
              el.id === "server-error" &&
              encodedJS === el.getAttribute("phx-disconnected")
            ) {
              window.__forkaServerDisconnectedRan = true;
              chan.rejoinTimer.timerCalc = () => 250;
              chan.rejoinTimer.reset();
              chan.rejoinTimer.scheduleTimeout();
            }
            return res;
          };

          chan.rejoinTimer.timerCalc = () => 60000;
          return view.id;
        }
        """,
        [is_function: true],
        fn view_id ->
          assert_receive {:lv_mounted, ^view_id, lv_pid}, 2_000
          Process.exit(lv_pid, :kill)
        end
      )
      |> assert_has("[data-phx-main].phx-server-error")
      |> assert_has("[data-phx-main].phx-connected")
      |> evaluate(
        """
        () =>
          window.__forkaReleaseServerFrames().then(() => {
            const mainView = document.querySelector("[data-phx-main]");
            const clientError = document.querySelector("#client-error");
            const serverError = document.querySelector("#server-error");
            const clientRect = clientError.getBoundingClientRect();
            const serverRect = serverError.getBoundingClientRect();
            const conn = window.liveSocket.socket.conn;

            return {
              disconnectedRan: window.__forkaServerDisconnectedRan,
              sameDoc: window.__forkaSameDoc === true,
              liveConnected:
                mainView.classList.contains("phx-connected") &&
                !mainView.classList.contains("phx-client-error") &&
                !mainView.classList.contains("phx-server-error"),
              wsOpen: Boolean(conn instanceof WebSocket && conn.readyState === WebSocket.OPEN),
              clientHidden:
                clientError.hasAttribute("hidden") &&
                getComputedStyle(clientError).display === "none" &&
                clientRect.width === 0 &&
                clientRect.height === 0,
              serverHidden:
                serverError.hasAttribute("hidden") &&
                getComputedStyle(serverError).display === "none" &&
                serverRect.width === 0 &&
                serverRect.height === 0
            };
          })
        """,
        [is_function: true],
        fn probe ->
          assert probe["disconnectedRan"],
                 "expected server-error phx-disconnected binding to run before rejoin, got: #{inspect(probe)}"

          assert probe["sameDoc"]
          assert probe["liveConnected"]
          assert probe["wsOpen"]

          assert probe["clientHidden"],
                 "expected #client-error hidden after releasing delayed frames on server rejoin, got: #{inspect(probe)}"

          assert probe["serverHidden"],
                 "expected #server-error hidden after releasing delayed frames on server rejoin, got: #{inspect(probe)}"
        end
      )
    after
      evaluate(
        session,
        "() => { if (window.__forkaRestoreServerRace) window.__forkaRestoreServerRace(); }",
        is_function: true
      )
    end
  end

  defp assert_keyboard_focus_clears_sticky_banner(conn, opts) do
    forward_start = Keyword.fetch!(opts, :forward_start)
    forward_dest = forward_start + 1
    reverse_start = Keyword.fetch!(opts, :reverse_start)
    reverse_dest = reverse_start - 1

    host = insert(:player, username: "anfitriao")

    rooms =
      for i <- 1..21 do
        name = "Sala #{String.pad_leading(Integer.to_string(i), 2, "0")}"
        insert(:game, owner: host, name: name, status: :lobby)
      end

    player = insert(:player, username: "lia")

    session =
      conn
      |> log_in(player)
      |> assert_has("#rooms-live-status", text: "21 salas")
      |> assert_has("#flash-info", text: "Bem-vindo de volta!")
      |> click(~s|#flash-info button[aria-label="fechar"]|)
      |> refute_has("#flash-info")

    # Archive only the first displayed room so clicking its button produces a real
    # in-place #flash-error while keeping 20 scrollable rooms in the directory.
    session =
      evaluate(
        session,
        """
        () => {
          const firstBtn = document.querySelector('#rooms-list button[phx-click="join_room"]');
          firstBtn.setAttribute("data-test-stale-room", "true");
          return firstBtn.getAttribute("phx-value-id");
        }
        """,
        [is_function: true],
        fn stale_id ->
          assert Enum.any?(rooms, &(&1.id == stale_id))
          Repo.update_all(from(g in Game, where: g.id == ^stale_id), set: [status: :archived])
        end
      )
      |> click(~s|button[data-test-stale-room="true"]|)
      |> assert_has("#flash-error", text: "Esta sala foi arquivada.")

    # Forward Tab: reach forward_start via native Tab from the exposed Conta button,
    # scroll so forward_dest sits completely beneath #flash-error inside the viewport,
    # then press real page-level Tab without focusing forward_dest via any locator.
    session =
      session
      |> tab_from_account_to_room_button(forward_start)
      |> scroll_room_button_under_banner(forward_start, forward_dest)
      |> page_press("Tab")
      |> assert_focused_room_button_clears_banner(forward_dest, "Tab")

    # Reverse Shift+Tab: advance via real Tab to reverse_start, scroll so reverse_dest
    # sits completely beneath #flash-error inside the viewport, then press real
    # page-level Shift+Tab.
    session
    |> advance_tabs_to_room_button(reverse_start)
    |> scroll_room_button_under_banner(reverse_start, reverse_dest)
    |> page_press("Shift+Tab")
    |> assert_focused_room_button_clears_banner(reverse_dest, "Shift+Tab")
  end

  defp tab_from_account_to_room_button(session, target_index) do
    session
    |> click(~s|summary[aria-label="Conta"]|)
    |> assert_has("header details[open]")
    |> click(~s|summary[aria-label="Conta"]|)
    |> refute_has("header details[open]")
    |> advance_tabs_to_room_button(target_index)
  end

  defp advance_tabs_to_room_button(session, target_index, remaining \\ 20)

  defp advance_tabs_to_room_button(_session, target_index, 0) do
    flunk("did not reach room button index #{target_index} via native Tab navigation")
  end

  defp advance_tabs_to_room_button(session, target_index, remaining) do
    reached? = :ets.new(:tab_reached, [:set, :private])

    try do
      session =
        evaluate(
          session,
          """
          () => {
            const buttons = Array.from(document.querySelectorAll('#rooms-list button[phx-click="join_room"]'));
            return document.activeElement === buttons[#{target_index}];
          }
          """,
          [is_function: true],
          fn matched -> :ets.insert(reached?, {:matched, matched}) end
        )

      case :ets.lookup(reached?, :matched) do
        [{:matched, true}] ->
          session

        _ ->
          session
          |> page_press("Tab")
          |> advance_tabs_to_room_button(target_index, remaining - 1)
      end
    after
      :ets.delete(reached?)
    end
  end

  defp scroll_room_button_under_banner(session, active_index, dest_index) do
    evaluate(
      session,
      """
      () => new Promise((resolve) => {
        requestAnimationFrame(() => {
          requestAnimationFrame(() => {
            const header = document.querySelector("header");
            const flashError = document.querySelector("#flash-error");
            const buttons = Array.from(document.querySelectorAll('#rooms-list button[phx-click="join_room"]'));
            const activeBtn = buttons[#{active_index}];
            const destBtn = buttons[#{dest_index}];

            const headerRect = header.getBoundingClientRect();
            const bannerHeight = flashError.getBoundingClientRect().height;
            const destDocTop = destBtn.getBoundingClientRect().top + window.scrollY;
            const destHeight = destBtn.getBoundingClientRect().height;
            const desiredTop = headerRect.bottom + Math.max(4, (bannerHeight - destHeight) / 2);

            window.scrollTo({ top: Math.round(destDocTop - desiredTop), behavior: "instant" });

            const bannerRect = flashError.getBoundingClientRect();
            const destRect = destBtn.getBoundingClientRect();
            const hitBefore = document.elementFromPoint(
              (destRect.left + destRect.right) / 2,
              (destRect.top + destRect.bottom) / 2
            );

            window.__forkaFocusExpectation = {
              destLabel: destBtn.getAttribute("aria-label"),
              scrollBefore: Math.round(window.scrollY)
            };

            resolve({
              activeMatchesStart: document.activeElement === activeBtn,
              destNotFocused: document.activeElement !== destBtn,
              destInViewport: destRect.top >= 0 && destRect.bottom <= window.innerHeight,
              destFullyBeneathBanner:
                destRect.top >= bannerRect.top - 1 && destRect.bottom <= bannerRect.bottom + 1,
              destCoveredByBanner: Boolean(hitBefore && flashError.contains(hitBefore)),
              scrolledY: window.scrollY
            });
          });
        });
      })
      """,
      [is_function: true],
      fn pre ->
        assert pre["activeMatchesStart"],
               "expected starting button to hold focus before key press, got: #{inspect(pre)}"

        assert pre["destNotFocused"],
               "expected destination button not to be focused before key press, got: #{inspect(pre)}"

        assert pre["destInViewport"] and pre["destFullyBeneathBanner"],
               "expected destination button inside viewport beneath banner before key press, got: #{inspect(pre)}"

        assert pre["destCoveredByBanner"],
               "expected banner to cover destination button before key press, got: #{inspect(pre)}"
      end
    )
  end

  defp assert_focused_room_button_clears_banner(session, expected_index, key_label) do
    evaluate(
      session,
      """
      () => new Promise((resolve) => {
        requestAnimationFrame(() => {
          requestAnimationFrame(() => {
            const header = document.querySelector("header");
            const flashError = document.querySelector("#flash-error");
            const buttons = Array.from(document.querySelectorAll('#rooms-list button[phx-click="join_room"]'));
            const expectedBtn = buttons[#{expected_index}];
            const active = document.activeElement;

            const headerRect = header.getBoundingClientRect();
            const bannerRect = flashError.getBoundingClientRect();
            const activeRect = active.getBoundingClientRect();
            const activeStyle = getComputedStyle(active);
            const outlineWidth = activeStyle.outlineStyle === "none" ? 0 : parseFloat(activeStyle.outlineWidth) || 0;
            const outlineOffset = outlineWidth > 0 ? Math.max(0, parseFloat(activeStyle.outlineOffset) || 0) : 0;
            const ringOutset = Math.max(4, Math.ceil(outlineWidth + outlineOffset));
            const centerHit = document.elementFromPoint(
              (activeRect.left + activeRect.right) / 2,
              (activeRect.top + activeRect.bottom) / 2
            );

            resolve({
              expectedLabel: window.__forkaFocusExpectation.destLabel,
              actualLabel: active.getAttribute("aria-label"),
              activeMatchesExpected: active === expectedBtn,
              focusVisible: active.matches(":focus-visible"),
              bannerBelowHeader:
                bannerRect.height > 0 && Math.abs(bannerRect.top - headerRect.bottom) <= 1,
              clearsBannerWithRing: activeRect.top >= bannerRect.bottom + ringOutset,
              fitsInViewport: activeRect.bottom <= window.innerHeight,
              minimalScroll: activeRect.top <= bannerRect.bottom + ringOutset + 16,
              centerHitOnControl: Boolean(centerHit && active.contains(centerHit)),
              scrollBefore: window.__forkaFocusExpectation.scrollBefore,
              scrollAfter: Math.round(window.scrollY),
              bannerBottom: Math.round(bannerRect.bottom),
              activeTop: Math.round(activeRect.top),
              ringOutset
            });
          });
        });
      })
      """,
      [is_function: true],
      fn probe ->
        assert probe["activeMatchesExpected"],
               "expected #{key_label} to focus #{inspect(probe["expectedLabel"])}, got: #{inspect(probe)}"

        assert probe["focusVisible"],
               "expected #{key_label} focus target to match :focus-visible, got: #{inspect(probe)}"

        assert probe["bannerBelowHeader"],
               "expected #flash-error to stay visible directly below header after #{key_label}, got: #{inspect(probe)}"

        assert probe["clearsBannerWithRing"],
               "expected focused control and focus ring below banner after #{key_label}, got: #{inspect(probe)}"

        assert probe["fitsInViewport"],
               "expected focused control within viewport after #{key_label}, got: #{inspect(probe)}"

        assert probe["minimalScroll"],
               "expected minimal instant scroll after #{key_label}, got: #{inspect(probe)}"

        assert probe["centerHitOnControl"],
               "expected center hit-test after #{key_label} to land on focused control, got: #{inspect(probe)}"
      end
    )
  end

  defp page_press(session, "Tab") do
    send_page_key(session, :keyboard_down, "Tab")
    send_page_key(session, :keyboard_up, "Tab")
    session
  end

  defp page_press(session, "Shift+Tab") do
    send_page_key(session, :keyboard_down, "Shift")
    send_page_key(session, :keyboard_down, "Tab")
    send_page_key(session, :keyboard_up, "Tab")
    send_page_key(session, :keyboard_up, "Shift")
    session
  end

  defp send_page_key(session, method, key) do
    timeout = Config.global(:timeout)

    resp =
      Connection.send(
        Supervisor.connection_name(),
        %{guid: session.page_id, method: method, params: %{key: key}},
        timeout
      )

    refute Map.has_key?(resp, :error),
           "Playwright #{method}(#{inspect(key)}) failed: #{inspect(resp)}"
  end
end
