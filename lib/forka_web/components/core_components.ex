defmodule ForkaWeb.CoreComponents do
  @moduledoc """
  Provides core UI components for Forka player screens and shared helpers.

  All player-facing primitives use Forka semantic tokens (`canvas`, `surface`,
  `sunken`, `ink`, `brand`, `hero`, `accent`, `success`, `warning`, `danger`)
  defined in `assets/css/app.css`. Icons are provided by Heroicons via `icon/1`.
  """
  use Phoenix.Component
  use Gettext, backend: ForkaWeb.Gettext

  alias Phoenix.HTML.Form
  alias Phoenix.LiveView.JS

  @doc """
  Renders a modal dialog.

  ## Examples

      <.modal id="confirm-modal">
        This is a modal.
      </.modal>

      <.modal id="confirm" on_cancel={JS.navigate(~p"/posts")}>
        This is another modal.
      </.modal>
  """
  attr :id, :string, required: true
  attr :show, :boolean, default: false
  attr :role, :string, default: "dialog", values: ~w(dialog alertdialog)
  attr :on_cancel, JS, default: %JS{}
  attr :focus_on_close, :string, default: nil
  slot :title
  slot :description
  slot :inner_block, required: true
  slot :actions

  def modal(assigns) do
    ~H"""
    <div
      id={@id}
      phx-mounted={@show && show_modal(@id)}
      phx-remove={hide_modal(@id, @focus_on_close)}
      data-cancel={JS.exec(@on_cancel, "phx-remove")}
      class="relative z-50 hidden"
    >
      <div
        id={"#{@id}-bg"}
        class="fixed inset-0 bg-hero/60 transition-opacity motion-reduce:transition-none"
        aria-hidden="true"
      />
      <div
        class="fixed inset-0 overflow-y-auto"
        aria-labelledby={"#{@id}-title"}
        aria-describedby={"#{@id}-description"}
        role={@role}
        aria-modal="true"
        tabindex="0"
      >
        <div class="flex min-h-full items-center justify-center p-4">
          <div class="w-full max-w-xl sm:p-6">
            <.focus_wrap
              id={"#{@id}-container"}
              phx-window-keydown={JS.exec("data-cancel", to: "##{@id}")}
              phx-key="escape"
              phx-click-away={JS.exec("data-cancel", to: "##{@id}")}
              class="relative hidden rounded-xl bg-surface p-6 text-ink shadow-5 ring-1 ring-line transition dark:shadow-none sm:p-8"
            >
              <div class="absolute top-4 right-4">
                <.icon_button
                  icon="hero-x-mark-solid"
                  aria_label={gettext("close")}
                  phx-click={JS.exec("data-cancel", to: "##{@id}")}
                />
              </div>
              <div id={"#{@id}-content"}>
                <h2
                  :if={@title != []}
                  id={"#{@id}-title"}
                  class="pr-12 font-display text-xl font-bold text-ink"
                >
                  {render_slot(@title)}
                </h2>
                <p
                  :if={@description != []}
                  id={"#{@id}-description"}
                  class="mt-2 text-sm text-ink-muted"
                >
                  {render_slot(@description)}
                </p>
                <div class={@title != [] && "mt-4"}>
                  {render_slot(@inner_block)}
                </div>
                <div :if={@actions != []} class="mt-6 flex flex-wrap justify-end gap-3">
                  {render_slot(@actions)}
                </div>
              </div>
            </.focus_wrap>
          </div>
        </div>
      </div>
    </div>
    """
  end

  @doc """
  Renders an anchored bottom sheet for game moments and mobile-first confirmations.

  With `variant="cura"`, uses the enabled `EX-02` vertical hero gradient
  (`from-hero to-hero-2`, `.agents/rules/ui-profile.md` §6), omits the sticky
  close header so a single celebration CTA closes the sheet, and accepts
  custom ARIA labels and explicit open/close focus targets.

  `variant="moment"` uses the same frameless layout as `"cura"` on solid `bg-hero`,
  without the `EX-02` gradient reserved for Cura.

  `variant="confirm"` renders a frameless left-aligned confirmation sheet with
  stacked full-width actions and no sticky close header.
  """
  attr :id, :string, required: true
  attr :show, :boolean, default: false
  attr :variant, :string, default: "default", values: ~w(default cura moment confirm)
  attr :tone, :string, default: "hero", values: ~w(hero light)
  attr :role, :string, default: "dialog", values: ~w(dialog alertdialog)
  attr :on_cancel, JS, default: %JS{}
  attr :aria_labelledby, :string, default: nil
  attr :aria_describedby, :string, default: nil
  attr :close_label, :string, default: nil
  attr :focus_on_open, :string, default: nil
  attr :focus_on_close, :string, default: nil
  slot :title
  slot :description
  slot :inner_block, required: true
  slot :actions

  def bottom_sheet(assigns) do
    ~H"""
    <div
      id={@id}
      data-bottom-sheet
      phx-mounted={@show && sheet_show_js(@id, @focus_on_open)}
      phx-remove={sheet_hide_js(@id, @focus_on_close)}
      data-cancel={JS.exec(@on_cancel, "phx-remove")}
      class={
        if(@variant in ~w(cura moment confirm),
          do: "fixed inset-0 z-50 hidden",
          else: "relative z-50 hidden"
        )
      }
    >
      <div
        id={"#{@id}-bg"}
        class="fixed inset-0 bg-hero/60 transition-opacity motion-reduce:transition-none"
        aria-hidden="true"
      />
      <div
        class={[
          "fixed inset-0 flex items-end justify-center",
          if(@variant in ~w(cura moment), do: "p-2 sm:p-3", else: "p-3")
        ]}
        aria-labelledby={@aria_labelledby || "#{@id}-title"}
        aria-describedby={@aria_describedby || (@description != [] && "#{@id}-description")}
        role={@role}
        aria-modal="true"
        tabindex="0"
      >
        <.focus_wrap
          id={"#{@id}-container"}
          phx-window-keydown={JS.exec("data-cancel", to: "##{@id}")}
          phx-key="escape"
          phx-click-away={JS.exec("data-cancel", to: "##{@id}")}
          class={[
            "forka-pop relative hidden w-full max-w-lg max-h-full flex-col overflow-hidden rounded-xl shadow-5 ring-1 transition motion-reduce:transition-none dark:shadow-none",
            sheet_surface_classes(@variant, @tone)
          ]}
        >
          <%!--
            The wrapper above must not scroll: `Phoenix.FocusWrap` focuses it when the
            show transition ends, and Chromium lets a scrollable box take focus, which
            pulled focus off the primary action. The content scrolls instead.
          --%>
          <div id={"#{@id}-content"} class="min-h-0 overflow-y-auto">
            <%= if @variant in ~w(cura moment confirm) do %>
              <div class={
                if(@variant == "confirm", do: "p-6 text-left", else: "px-3 py-6 text-center sm:p-8")
              }>
                <div>
                  {render_slot(@inner_block)}
                </div>
                <%!--
                  Pinned to the bottom of the scroll area, so the primary action is in view
                  when it takes focus and the browser has no reason to scroll the dialog.
                --%>
                <div
                  :if={@actions != []}
                  class={[
                    "sticky bottom-0 z-10 mt-3 -mb-6 pb-6 pt-3",
                    @variant != "confirm" && "-mx-3 px-3 sm:-mx-8 sm:-mb-8 sm:px-8 sm:pb-8",
                    @variant == "confirm" && "-mx-6 flex flex-col gap-3 px-6",
                    sheet_footer_classes(@variant, @tone)
                  ]}
                >
                  {render_slot(@actions)}
                </div>
              </div>
            <% else %>
              <div class={[
                "sticky top-0 z-10 flex items-center justify-between gap-4 px-6 pt-6 pb-3",
                if(@tone == "hero", do: "bg-hero", else: "bg-surface")
              ]}>
                <h2
                  :if={@title != []}
                  id={"#{@id}-title"}
                  class="min-w-0 flex-1 truncate font-display text-2xl font-bold"
                >
                  {render_slot(@title)}
                </h2>
                <div :if={@title == []} class="flex-1" />
                <button
                  id={"#{@id}-close"}
                  type="button"
                  phx-click={JS.exec("data-cancel", to: "##{@id}")}
                  aria-label={@close_label || gettext("close")}
                  class={[
                    "inline-flex size-11 shrink-0 items-center justify-center rounded-md transition-colors",
                    if(@tone == "hero",
                      do: "text-hero-muted hover:bg-hero-2 hover:text-hero-ink",
                      else: "text-ink-muted hover:bg-sunken hover:text-ink"
                    )
                  ]}
                >
                  <.icon name="hero-x-mark-solid" class="size-5" />
                </button>
              </div>
              <div class="px-6 pb-6">
                <p
                  :if={@description != []}
                  id={"#{@id}-description"}
                  class={[
                    "mb-4 text-sm",
                    if(@tone == "hero", do: "text-hero-muted", else: "text-ink-muted")
                  ]}
                >
                  {render_slot(@description)}
                </p>
                <div class={@title != [] && @description == [] && "mt-2"}>
                  {render_slot(@inner_block)}
                </div>
                <div :if={@actions != []} class="mt-6 flex flex-wrap justify-end gap-3">
                  {render_slot(@actions)}
                </div>
              </div>
            <% end %>
          </div>
        </.focus_wrap>
      </div>
    </div>
    """
  end

  # The footer covers what scrolls under it with the colour the box has at its bottom edge.
  defp sheet_footer_classes("cura", _tone), do: "bg-hero-2"
  defp sheet_footer_classes("moment", _tone), do: "bg-hero"
  defp sheet_footer_classes("confirm", "hero"), do: "bg-hero"
  defp sheet_footer_classes("confirm", "light"), do: "bg-surface"

  defp sheet_surface_classes("cura", _tone),
    do: "bg-linear-to-b from-hero to-hero-2 text-hero-ink ring-hero-muted/20"

  defp sheet_surface_classes("moment", _tone),
    do: "bg-hero text-hero-ink ring-hero-muted/20"

  defp sheet_surface_classes("confirm", "hero"),
    do: "bg-hero text-hero-ink ring-hero-muted/20"

  defp sheet_surface_classes("confirm", "light"),
    do: "bg-surface text-ink ring-line"

  defp sheet_surface_classes("default", "hero"),
    do: "bg-hero text-hero-ink ring-line/20"

  defp sheet_surface_classes("default", "light"),
    do: "bg-surface text-ink ring-line"

  @doc """
  Renders a flash notice positioned to fill a bounded, positioned parent container.

  Prefer `<.flash_group flash={@flash} />`, which supplies the sticky reserved
  slot below the header and layers connection errors above regular notices.
  When rendering `<.flash>` directly, wrap it in a bounded positioned parent
  (such as `relative h-24 w-full sm:h-16`) because the notice uses
  `absolute inset-0`.

  ## Examples

      <div class="relative h-24 w-full sm:h-16">
        <.flash kind={:info} flash={@flash} />
      </div>

      <div class="relative h-24 w-full sm:h-16">
        <.flash kind={:info} title="Notice">Welcome back!</.flash>
      </div>
  """
  attr :id, :string, doc: "the optional id of flash container"
  attr :flash, :map, default: %{}, doc: "the map of flash messages to display"
  attr :title, :string, default: nil
  attr :kind, :atom, values: [:info, :error], doc: "used for styling and flash lookup"
  attr :dismissible, :boolean, default: true, doc: "whether clicking the flash dismisses it"
  attr :class, :any, default: nil, doc: "layout classes (e.g. stacking order inside flash_group)"
  attr :rest, :global, doc: "the arbitrary HTML attributes to add to the flash container"

  slot :inner_block, doc: "the optional inner block that renders the flash message"

  def flash(assigns) do
    assigns = assign_new(assigns, :id, fn -> "flash-#{assigns.kind}" end)

    ~H"""
    <div
      :if={msg = render_slot(@inner_block) || Phoenix.Flash.get(@flash, @kind)}
      id={@id}
      phx-click={
        @dismissible && JS.push("lv:clear-flash", value: %{key: @kind}) |> hide_flash("##{@id}")
      }
      role="alert"
      class={[
        "pointer-events-auto absolute inset-0 overflow-y-auto border-b px-4 sm:px-6",
        @dismissible && "cursor-pointer",
        @kind == :info && "border-success-ink/30 bg-success-soft text-success-ink",
        @kind == :error && "border-danger-ink/30 bg-danger-soft text-danger-ink",
        @class
      ]}
      {@rest}
    >
      <div class="mx-auto flex min-h-full max-w-5xl items-center justify-between gap-2 py-1 sm:py-2">
        <div class="flex min-w-0 flex-1 items-center gap-2 text-sm leading-5">
          <.icon :if={@kind == :info} name="hero-information-circle-mini" class="size-5 shrink-0" />
          <.icon
            :if={@kind == :error}
            name="hero-exclamation-circle-mini"
            class="size-5 shrink-0"
          />
          <p class="min-w-0 flex-1">
            <span :if={@title} class="font-bold">{@title}</span>{if @title, do: " "}<span>{msg}</span>
          </p>
        </div>
        <button
          :if={@dismissible}
          type="button"
          class="inline-flex size-11 shrink-0 items-center justify-center rounded-md transition-colors hover:ring-1 hover:ring-inset hover:ring-current"
          aria-label={gettext("close")}
        >
          <.icon name="hero-x-mark-solid" class="size-5" />
        </button>
      </div>
    </div>
    """
  end

  @doc """
  Shows the flash group with standard titles and content in a sticky reserved
  slot directly below the player header (or at the top of the viewport on
  headerless pages).

  The wrapper reserves vertical space in normal flow so content never shifts
  when notices appear or clear, sticks below the header while scrolling so
  connection and in-place errors remain visible, and uses `pointer-events-none`
  so an empty slot never blocks clicks on underlying content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div
      id={@id}
      class="pointer-events-none sticky top-[var(--flash-slot-top,0px)] z-20 h-24 w-full sm:h-16"
    >
      <.flash kind={:info} title={gettext("Success!")} flash={@flash} class="z-10" />
      <.flash kind={:error} title={gettext("Error!")} flash={@flash} class="z-10" />
      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        dismissible={false}
        class="z-20"
        phx-disconnected={JS.remove_attribute("hidden", to: ".phx-client-error #client-error")}
        phx-connected={JS.set_attribute({"hidden", ""}, to: "#client-error")}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="size-4 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        dismissible={false}
        class="z-20"
        phx-disconnected={JS.remove_attribute("hidden", to: ".phx-server-error #server-error")}
        phx-connected={JS.set_attribute({"hidden", ""}, to: "#server-error")}
        hidden
      >
        {gettext("Hang in there while we get back on track")}
        <.icon name="hero-arrow-path" class="size-4 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Renders an inline alert banner.
  """
  attr :tone, :string, default: "info", values: ~w(info success warning danger)
  attr :title, :string, default: nil
  attr :role, :string, default: "status", values: ~w(status alert)
  attr :class, :string, default: nil
  slot :actions
  slot :inner_block, required: true

  def alert(assigns) do
    ~H"""
    <div
      role={@role}
      class={[
        "flex items-start gap-3 rounded-lg p-4 ring-2 ring-inset",
        alert_tone_class(@tone),
        @class
      ]}
    >
      <.icon name={alert_icon(@tone)} class="size-5 shrink-0" />
      <div class="min-w-0 flex-1">
        <p :if={@title} class="text-sm font-bold">{@title}</p>
        <div class="text-sm leading-6">{render_slot(@inner_block)}</div>
        <div :if={@actions != []} class="mt-3 flex flex-wrap gap-2">
          {render_slot(@actions)}
        </div>
      </div>
    </div>
    """
  end

  defp alert_tone_class("info"), do: "bg-brand-soft text-brand-ink ring-brand-ink/30"
  defp alert_tone_class("success"), do: "bg-success-soft text-success-ink ring-success-ink/30"
  defp alert_tone_class("warning"), do: "bg-warning-soft text-warning-ink ring-warning-ink/30"
  defp alert_tone_class("danger"), do: "bg-danger-soft text-danger-ink ring-danger-ink/30"

  defp alert_icon("info"), do: "hero-information-circle-mini"
  defp alert_icon("success"), do: "hero-check-circle-mini"
  defp alert_icon("warning"), do: "hero-exclamation-triangle-mini"
  defp alert_icon("danger"), do: "hero-exclamation-circle-mini"

  @doc """
  Renders an inline live-announced status toast pill.
  """
  attr :id, :string, default: nil
  attr :tone, :string, default: "hero", values: ~w(hero warning success)
  attr :class, :string, default: nil
  slot :inner_block, required: true

  def status_toast(assigns) do
    ~H"""
    <div
      id={@id}
      role="status"
      aria-live="polite"
      class={[
        "forka-pop inline-flex items-center gap-2 rounded-md px-4 py-2 text-sm font-bold shadow-3 dark:shadow-none",
        status_toast_tone_class(@tone),
        @class
      ]}
    >
      {render_slot(@inner_block)}
    </div>
    """
  end

  defp status_toast_tone_class("hero"), do: "bg-hero text-hero-ink"

  defp status_toast_tone_class("warning"),
    do: "bg-warning-soft text-warning-ink ring-1 ring-warning-ink/30"

  defp status_toast_tone_class("success"),
    do: "bg-success-soft text-success-ink ring-1 ring-success-ink/30"

  @doc """
  Renders a simple form.

  ## Examples

      <.simple_form for={@form} phx-change="validate" phx-submit="save">
        <.input field={@form[:email]} label="Email"/>
        <.input field={@form[:username]} label="Username" />
        <:actions>
          <.button>Save</.button>
        </:actions>
      </.simple_form>
  """
  attr :for, :any, required: true, doc: "the data structure for the form"
  attr :as, :any, default: nil, doc: "the server side parameter to collect all input under"

  attr :rest, :global,
    include: ~w(autocomplete name rel action enctype method novalidate target multipart),
    doc: "the arbitrary HTML attributes to apply to the form tag"

  slot :alert, doc: "optional reserved region at the top of the form for form-level alerts"
  slot :inner_block, required: true
  slot :actions, doc: "the slot for form actions, such as a submit button"

  def simple_form(assigns) do
    ~H"""
    <.form :let={f} for={@for} as={@as} {@rest}>
      <div
        :if={@alert != []}
        id={@rest[:id] && "#{@rest[:id]}-alert"}
        class="mt-4 flex min-h-24 items-center sm:min-h-16"
      >
        {render_slot(@alert, f)}
      </div>
      <div class={[if(@alert != [], do: "mt-4", else: "mt-8"), "space-y-6 bg-transparent"]}>
        {render_slot(@inner_block, f)}
        <div :for={action <- @actions} class="mt-2 flex items-center justify-between gap-6">
          {render_slot(action, f)}
        </div>
      </div>
    </.form>
    """
  end

  @doc """
  Renders a tactile button or link styled with Forka tokens.

  ## Examples

      <.button>Send!</.button>
      <.button variant="secondary" phx-click="go">Cancel</.button>
      <.button navigate={~p"/rooms/new"}>Nova sala</.button>

  The `adaptive` variant is a 44px icon-only button on phones and the secondary
  button (label visible) from `lg`. It sets its own size, so `size` is ignored.
  The caller renders both parts: an icon with `lg:hidden` and a label with
  `hidden lg:inline`.
  """
  attr :type, :string, default: nil

  attr :variant, :string,
    default: "primary",
    values: ~w(primary secondary link danger danger-link ghost adaptive)

  attr :size, :string, default: "md", values: ~w(sm md lg)
  attr :full, :boolean, default: false
  attr :class, :string, default: nil
  attr :navigate, :any, default: nil
  attr :patch, :any, default: nil
  attr :href, :any, default: nil
  attr :method, :string, default: nil
  attr :rest, :global, include: ~w(disabled form name value)

  slot :inner_block, required: true

  def button(assigns) do
    ~H"""
    <%= if @navigate || @patch || @href do %>
      <.link
        navigate={@navigate}
        patch={@patch}
        href={@href}
        method={@method}
        class={button_classes(@variant, @size, @full, @class)}
        {@rest}
      >
        {render_slot(@inner_block)}
      </.link>
    <% else %>
      <button
        type={@type}
        class={button_classes(@variant, @size, @full, @class)}
        {@rest}
      >
        {render_slot(@inner_block)}
      </button>
    <% end %>
    """
  end

  defp button_classes(variant, size, full, extra_class) do
    [
      "phx-submit-loading:opacity-75 inline-flex items-center justify-center gap-2 rounded-md transition",
      "disabled:bg-sunken disabled:text-ink-subtle disabled:ring-2 disabled:ring-inset disabled:ring-line disabled:shadow-none disabled:cursor-not-allowed disabled:active:translate-y-0",
      button_variant_class(variant),
      button_size_class(variant, size),
      full && "w-full",
      extra_class
    ]
  end

  defp button_variant_class("primary") do
    "bg-brand text-on-brand font-display font-bold shadow-lip-brand ring-1 ring-inset ring-brand-lip hover:bg-brand-strong active:translate-y-1 active:shadow-none"
  end

  defp button_variant_class("secondary") do
    "bg-surface text-ink font-display font-bold ring-2 ring-inset ring-line-strong shadow-lip-secondary hover:bg-canvas active:translate-y-1 active:shadow-none"
  end

  defp button_variant_class("adaptive") do
    "text-ink-muted hover:bg-sunken hover:text-ink lg:bg-surface lg:text-ink lg:font-display lg:font-bold lg:ring-2 lg:ring-inset lg:ring-line-strong lg:shadow-lip-secondary lg:hover:bg-canvas lg:active:translate-y-1 lg:active:shadow-none"
  end

  defp button_variant_class("danger") do
    "bg-danger text-on-danger font-display font-bold shadow-lip-danger hover:bg-danger-strong active:translate-y-1 active:shadow-none"
  end

  defp button_variant_class("link") do
    "bg-transparent text-brand-ink font-semibold underline underline-offset-4 hover:text-ink"
  end

  defp button_variant_class("danger-link") do
    "bg-transparent text-danger-ink font-semibold underline underline-offset-4 hover:text-ink"
  end

  defp button_variant_class("ghost") do
    "bg-transparent text-ink-muted font-semibold hover:bg-sunken hover:text-ink"
  end

  defp button_size_class(variant, _size) when variant in ["link", "danger-link"],
    do: "min-h-11 px-2 text-sm"

  defp button_size_class("adaptive", _size),
    do: "size-11 shrink-0 lg:w-auto lg:min-h-11 lg:whitespace-nowrap lg:px-4 lg:text-base"

  defp button_size_class(_variant, "sm"), do: "min-h-11 px-3 text-sm"
  defp button_size_class(_variant, "md"), do: "min-h-11 px-4 text-base"
  defp button_size_class(_variant, "lg"), do: "min-h-12 px-6 text-lg"

  @doc """
  Renders a 44x44px icon button or link with a required accessible label.
  """
  attr :icon, :string, required: true
  attr :aria_label, :string, required: true
  attr :type, :string, default: "button"
  attr :navigate, :any, default: nil
  attr :patch, :any, default: nil
  attr :href, :any, default: nil
  attr :class, :string, default: nil
  attr :rest, :global, include: ~w(disabled form name value)

  def icon_button(assigns) do
    ~H"""
    <%= if @navigate || @patch || @href do %>
      <.link
        navigate={@navigate}
        patch={@patch}
        href={@href}
        aria-label={@aria_label}
        class={[
          "inline-flex size-11 items-center justify-center rounded-md text-ink-muted transition-colors",
          "hover:bg-sunken hover:text-ink",
          @class
        ]}
        {@rest}
      >
        <.icon name={@icon} class="size-5" />
      </.link>
    <% else %>
      <button
        type={@type}
        aria-label={@aria_label}
        class={[
          "inline-flex size-11 items-center justify-center rounded-md text-ink-muted transition-colors",
          "hover:bg-sunken hover:text-ink disabled:cursor-not-allowed disabled:opacity-50",
          @class
        ]}
        {@rest}
      >
        <.icon name={@icon} class="size-5" />
      </button>
    <% end %>
    """
  end

  @doc """
  Renders an input with label, optional helper hint, and error messages.
  """
  attr :id, :any, default: nil
  attr :name, :any
  attr :label, :string, default: nil
  attr :hint, :string, default: nil
  attr :value, :any

  attr :type, :string,
    default: "text",
    values: ~w(checkbox color date datetime-local email file month number password
               range search select tel text textarea time url week)

  attr :field, Phoenix.HTML.FormField,
    doc: "a form field struct retrieved from the form, for example: @form[:email]"

  attr :errors, :list, default: []

  attr :tiles, :list,
    default: nil,
    doc: """
    letter-tile mode for short codes: up to six characters to show in six tiles. The
    text input lies transparently over the tiles, so typing and paste reach it; the
    label, ARIA and the feedback block stay as in the plain input.
    """

  attr :checked, :boolean, doc: "the checked flag for checkbox inputs"
  attr :prompt, :string, default: nil, doc: "the prompt for select inputs"
  attr :options, :list, doc: "the options to pass to Form.options_for_select/2"
  attr :multiple, :boolean, default: false, doc: "the multiple flag for select inputs"

  attr :rest, :global,
    include: ~w(accept autocomplete capture cols disabled form list max maxlength min minlength
                multiple pattern placeholder readonly required rows size step)

  def input(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    errors = if Phoenix.Component.used_input?(field), do: field.errors, else: []

    assigns
    |> assign(field: nil, id: assigns.id || field.id)
    |> assign(:errors, Enum.map(errors, &translate_error(&1)))
    |> assign_new(:name, fn -> if assigns.multiple, do: field.name <> "[]", else: field.name end)
    |> assign_new(:value, fn -> field.value end)
    |> input()
  end

  def input(%{type: "checkbox"} = assigns) do
    assigns =
      assign_new(assigns, :checked, fn ->
        Form.normalize_value("checkbox", assigns[:value])
      end)

    ~H"""
    <div>
      <label class="flex min-h-11 items-center gap-3 text-sm font-semibold text-ink">
        <input type="hidden" name={@name} value="false" disabled={@rest[:disabled]} />
        <input
          type="checkbox"
          id={@id}
          name={@name}
          value="true"
          checked={@checked}
          aria-invalid={@errors != [] && "true"}
          aria-describedby={input_feedback_id(@id, @errors, @hint)}
          class={[
            "size-6 rounded-sm bg-sunken accent-brand focus:ring-0",
            @errors == [] && "border-line-strong",
            @errors != [] && "border-danger"
          ]}
          {@rest}
        />
        <span>{@label}</span>
      </label>
      <div id={@id && "#{@id}-feedback"} class="mt-1 min-h-6">
        <.error :for={msg <- @errors}>{msg}</.error>
        <p :if={@hint && @errors == []} class="text-xs text-ink-subtle">{@hint}</p>
      </div>
    </div>
    """
  end

  def input(%{type: "select"} = assigns) do
    ~H"""
    <div>
      <.label for={@id}>{@label}</.label>
      <select
        id={@id}
        name={@name}
        aria-invalid={@errors != [] && "true"}
        aria-describedby={input_feedback_id(@id, @errors, @hint)}
        class={[
          "mt-2 block min-h-12 w-full rounded-md bg-sunken px-3 py-2 text-ink ring-2 ring-inset focus:outline-none sm:text-sm",
          @errors == [] && "ring-line-strong focus:ring-brand-ink",
          @errors != [] && "ring-danger focus:ring-danger"
        ]}
        multiple={@multiple}
        {@rest}
      >
        <option :if={@prompt} value="">{@prompt}</option>
        {Form.options_for_select(@options, @value)}
      </select>
      <div id={@id && "#{@id}-feedback"} class="mt-1 min-h-6">
        <.error :for={msg <- @errors}>{msg}</.error>
        <p :if={@hint && @errors == []} class="text-xs text-ink-subtle">{@hint}</p>
      </div>
    </div>
    """
  end

  def input(%{type: "textarea"} = assigns) do
    ~H"""
    <div>
      <.label for={@id}>{@label}</.label>
      <textarea
        id={@id}
        name={@name}
        aria-invalid={@errors != [] && "true"}
        aria-describedby={input_feedback_id(@id, @errors, @hint)}
        class={[
          "mt-2 block min-h-24 w-full rounded-md bg-sunken px-3 py-2 text-ink placeholder:text-ink-subtle ring-2 ring-inset focus:outline-none sm:text-sm sm:leading-6",
          @errors == [] && "ring-line-strong focus:ring-brand-ink",
          @errors != [] && "ring-danger focus:ring-danger"
        ]}
        {@rest}
      >{Form.normalize_value("textarea", @value)}</textarea>
      <div id={@id && "#{@id}-feedback"} class="mt-1 min-h-6">
        <.error :for={msg <- @errors}>{msg}</.error>
        <p :if={@hint && @errors == []} class="text-xs text-ink-subtle">{@hint}</p>
      </div>
    </div>
    """
  end

  def input(%{tiles: tiles} = assigns) when is_list(tiles) do
    assigns = assign(assigns, :next_index, length(tiles))

    ~H"""
    <div>
      <.label for={@id}>{@label}</.label>
      <div class="group relative mt-2 w-full max-w-xs">
        <div aria-hidden="true" class="grid grid-cols-6 gap-2">
          <span
            :for={index <- 0..5}
            id={@id && "#{@id}-tile-#{index}"}
            class={[
              "grid h-14 place-items-center rounded-sm font-display text-2xl font-bold xs:text-3xl",
              input_tile_classes(Enum.at(@tiles, index), index == @next_index, @errors != [])
            ]}
          >
            {Enum.at(@tiles, index)}
          </span>
        </div>
        <input
          type={@type}
          name={@name}
          id={@id}
          value={Form.normalize_value(@type, @value)}
          aria-invalid={@errors != [] && "true"}
          aria-describedby={input_feedback_id(@id, @errors, @hint)}
          class="absolute inset-0 size-full cursor-text rounded-sm border-0 bg-transparent p-0 text-transparent caret-transparent selection:bg-transparent"
          {@rest}
        />
      </div>
      <div id={@id && "#{@id}-feedback"} aria-live="polite" class="mt-1 min-h-6">
        <.error :for={msg <- @errors}>{msg}</.error>
        <p :if={@hint && @errors == []} class="text-xs text-ink-subtle">{@hint}</p>
      </div>
    </div>
    """
  end

  def input(assigns) do
    ~H"""
    <div>
      <.label for={@id}>{@label}</.label>
      <input
        type={@type}
        name={@name}
        id={@id}
        value={Form.normalize_value(@type, @value)}
        aria-invalid={@errors != [] && "true"}
        aria-describedby={input_feedback_id(@id, @errors, @hint)}
        class={[
          "form-input mt-2 block min-h-12 w-full rounded-md border-0 bg-sunken px-3 py-2 text-ink placeholder:text-ink-subtle ring-2 ring-inset focus:ring-2 focus:ring-inset focus:outline-none sm:text-sm sm:leading-6",
          @errors == [] && "ring-line-strong focus:ring-brand-ink",
          @errors != [] && "ring-danger focus:ring-danger"
        ]}
        {@rest}
      />
      <div id={@id && "#{@id}-feedback"} class="mt-1 min-h-6">
        <.error :for={msg <- @errors}>{msg}</.error>
        <p :if={@hint && @errors == []} class="text-xs text-ink-subtle">{@hint}</p>
      </div>
    </div>
    """
  end

  defp input_feedback_id(id, errors, hint)
       when not is_nil(id) and (errors != [] or not is_nil(hint)),
       do: "#{id}-feedback"

  defp input_feedback_id(_id, _errors, _hint), do: nil

  defp input_tile_classes(char, next?, invalid?) do
    [
      "shadow-lip-tile-lg ring-2 ring-inset",
      if(char, do: "bg-tile text-ink", else: "bg-sunken"),
      if(invalid?, do: "ring-danger", else: "ring-line-strong"),
      if(is_nil(char) and next? and not invalid?, do: "group-focus-within:ring-brand-ink")
    ]
  end

  @doc """
  Renders a label.
  """
  attr :for, :string, default: nil
  slot :inner_block, required: true

  def label(assigns) do
    ~H"""
    <label for={@for} class="block text-sm font-bold leading-6 text-ink">
      {render_slot(@inner_block)}
    </label>
    """
  end

  @doc """
  Generates a generic error message.
  """
  slot :inner_block, required: true

  def error(assigns) do
    ~H"""
    <p class="flex items-center gap-2 text-sm leading-6 text-danger-ink">
      <.icon name="hero-exclamation-circle-mini" class="size-4 shrink-0" />
      <span>{render_slot(@inner_block)}</span>
    </p>
    """
  end

  @doc """
  Renders an accessible tactile toggle switch.

  The look follows `aria-checked`, so a client hook can turn it on and off by changing that
  attribute alone. The button is 44px tall around a 32px track.
  """
  attr :id, :string, required: true
  attr :checked, :boolean, default: false
  attr :label, :string, required: true
  attr :description, :string, default: nil
  attr :disabled, :boolean, default: false
  attr :class, :string, default: nil
  attr :rest, :global

  def switch(assigns) do
    ~H"""
    <div class={["flex items-center justify-between gap-4", @class]}>
      <div class="min-w-0">
        <span id={"#{@id}-label"} class="block text-sm font-bold text-ink">{@label}</span>
        <span :if={@description} id={"#{@id}-description"} class="block text-xs text-ink-subtle">
          {@description}
        </span>
      </div>
      <button
        id={@id}
        type="button"
        role="switch"
        aria-checked={to_string(@checked)}
        aria-labelledby={"#{@id}-label"}
        aria-describedby={@description && "#{@id}-description"}
        disabled={@disabled}
        class={[
          "group inline-flex h-11 w-14 shrink-0 cursor-pointer items-center rounded-full",
          @disabled && "cursor-not-allowed opacity-50"
        ]}
        {@rest}
      >
        <span
          aria-hidden="true"
          class="flex h-8 w-14 items-center rounded-full bg-line-strong p-1 transition-colors motion-reduce:transition-none group-aria-checked:bg-success-700"
        >
          <span class="size-6 rounded-full bg-white shadow-1 transition-transform motion-reduce:transition-none group-aria-checked:translate-x-6" />
        </span>
      </button>
    </div>
    """
  end

  @doc """
  Renders a segmented radiogroup control.

  Selecting an option pushes `%{"option" => value}` to the `on_select` event.
  """
  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :value, :any, required: true
  attr :options, :list, required: true
  attr :on_select, :string, required: true
  attr :cols, :integer, default: nil
  attr :class, :string, default: nil
  attr :rest, :global

  def segmented_control(%{on_select: on_select} = assigns)
      when is_binary(on_select) and on_select != "" do
    has_selected? =
      Enum.any?(assigns.options, fn {opt_value, _} -> opt_value == assigns.value end)

    assigns = assign(assigns, :has_selected?, has_selected?)

    ~H"""
    <div
      id={@id}
      role="radiogroup"
      aria-label={@label}
      phx-hook="SegmentedControl"
      class={[
        "grid gap-1 rounded-md bg-sunken p-1 ring-1 ring-line",
        segmented_cols_class(@cols),
        @class
      ]}
      {@rest}
    >
      <button
        :for={{{opt_value, opt_label}, idx} <- Enum.with_index(@options)}
        type="button"
        role="radio"
        aria-checked={to_string(@value == opt_value)}
        tabindex={if(@value == opt_value or (!@has_selected? and idx == 0), do: "0", else: "-1")}
        phx-click={@on_select}
        phx-value-option={opt_value}
        class={[
          "min-h-11 rounded-sm px-3 font-display text-sm font-bold transition",
          if(@value == opt_value,
            do: "bg-surface text-ink shadow-lip-tile ring-2 ring-inset ring-line-strong",
            else: "text-ink-muted hover:text-ink"
          )
        ]}
      >
        {opt_label}
      </button>
    </div>
    """
  end

  defp segmented_cols_class(2), do: "grid-cols-2"
  defp segmented_cols_class(3), do: "grid-cols-3"
  defp segmented_cols_class(4), do: "grid-cols-4"
  defp segmented_cols_class(5), do: "grid-cols-5"
  defp segmented_cols_class(6), do: "grid-cols-6"
  defp segmented_cols_class(_), do: "grid-flow-col auto-cols-fr"

  @doc """
  Renders a surface card.

  Supports `"stacked"` (default) and `"inline_header"` layouts, plus `"responsive"`
  padding (`p-4 sm:p-6`) for card grids.
  """
  attr :id, :string, default: nil
  attr :padding, :string, default: "md", values: ~w(none sm md lg responsive)
  attr :layout, :string, default: "stacked", values: ~w(stacked inline_header)
  attr :bordered, :boolean, default: false
  attr :class, :string, default: nil
  slot :badge
  slot :title
  slot :meta
  slot :inner_block, required: true
  slot :actions
  attr :rest, :global

  def card(assigns) do
    ~H"""
    <article
      id={@id}
      aria-labelledby={@id && @title != [] && "#{@id}-title"}
      class={[
        "rounded-lg bg-surface text-ink shadow-2 dark:shadow-none",
        @layout == "inline_header" && "flex h-full flex-col justify-between gap-4",
        @bordered && "ring-1 ring-line",
        card_padding(@padding),
        @class
      ]}
      {@rest}
    >
      <%= if @layout == "inline_header" do %>
        <div class="flex flex-col gap-3">
          <div :if={@title != [] || @badge != []} class="flex items-start justify-between gap-3">
            <h2
              :if={@title != []}
              id={@id && "#{@id}-title"}
              class="min-w-0 flex-1 truncate font-display text-xl font-bold leading-tight text-ink"
            >
              {render_slot(@title)}
            </h2>
            <div :if={@badge != []} class="shrink-0">{render_slot(@badge)}</div>
          </div>
          {render_slot(@inner_block)}
        </div>
        <div :if={@actions != []} class="flex flex-wrap items-center justify-end gap-2">
          {render_slot(@actions)}
        </div>
      <% else %>
        <div :if={@badge != [] || @meta != []} class="mb-3 flex items-center justify-between gap-2">
          <div>{render_slot(@badge)}</div>
          <div class="text-xs font-semibold text-ink-subtle">{render_slot(@meta)}</div>
        </div>
        <h2
          :if={@title != []}
          id={@id && "#{@id}-title"}
          class="font-display text-xl font-bold text-ink"
        >
          {render_slot(@title)}
        </h2>
        <div class={@title != [] && "mt-2"}>
          {render_slot(@inner_block)}
        </div>
        <div :if={@actions != []} class="mt-4 flex flex-wrap items-center gap-2">
          {render_slot(@actions)}
        </div>
      <% end %>
    </article>
    """
  end

  defp card_padding("none"), do: "p-0"
  defp card_padding("sm"), do: "p-4"
  defp card_padding("md"), do: "p-6"
  defp card_padding("lg"), do: "p-8"
  defp card_padding("responsive"), do: "p-4 sm:p-6"

  @doc """
  Renders a toggle filter chip with `aria-pressed`.
  """
  attr :pressed, :boolean, default: false
  attr :disabled, :boolean, default: false
  attr :class, :string, default: nil
  attr :rest, :global
  slot :inner_block, required: true

  def chip(assigns) do
    ~H"""
    <button
      type="button"
      aria-pressed={to_string(@pressed)}
      disabled={@disabled}
      class={[
        "inline-flex min-h-11 items-center gap-2 rounded-full px-4 text-sm font-extrabold transition-colors",
        if(@pressed,
          do: "bg-ink text-canvas",
          else: "bg-sunken text-ink-muted ring-1 ring-inset ring-line hover:text-ink"
        ),
        @disabled && "cursor-not-allowed opacity-50",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  @doc """
  Renders a soft status badge pill.
  """
  attr :tone, :string, default: "neutral", values: ~w(neutral brand accent success warning danger)
  attr :icon, :string, default: nil
  attr :class, :string, default: nil
  slot :inner_block, required: true

  def badge(assigns) do
    ~H"""
    <span class={[
      "inline-flex items-center gap-1 rounded-full px-3 py-1 text-xs font-extrabold",
      badge_tone_class(@tone),
      @class
    ]}>
      <.icon :if={@icon} name={@icon} class="size-4 shrink-0" />
      <span>{render_slot(@inner_block)}</span>
    </span>
    """
  end

  defp badge_tone_class("neutral"), do: "bg-sunken text-ink-muted ring-1 ring-inset ring-line"
  defp badge_tone_class("brand"), do: "bg-brand-soft text-brand-ink"
  defp badge_tone_class("accent"), do: "bg-accent-soft text-accent-ink"
  defp badge_tone_class("success"), do: "bg-success-soft text-success-ink"
  defp badge_tone_class("warning"), do: "bg-warning-soft text-warning-ink"
  defp badge_tone_class("danger"), do: "bg-danger-soft text-danger-ink"

  @doc """
  Renders a player avatar circle with initial and deterministic player colour (1..6).
  An eliminated avatar with `on_dark` uses the `hero-out` fill for hero sheets.
  """
  attr :initial, :string, default: nil
  attr :name, :string, default: nil
  attr :player_index, :integer, default: 1
  attr :size, :string, default: "md", values: ~w(xs sm md lg)
  attr :eliminated, :boolean, default: false

  attr :on_dark, :boolean,
    default: false,
    doc: "on a hero surface; changes only the eliminated look"

  attr :class, :string, default: nil

  def avatar(assigns) do
    letter =
      cond do
        is_binary(assigns.initial) and assigns.initial != "" ->
          assigns.initial |> String.first() |> String.upcase()

        is_binary(assigns.name) and assigns.name != "" ->
          assigns.name |> String.first() |> String.upcase()

        true ->
          "?"
      end

    assigns = assign(assigns, :letter, letter)

    ~H"""
    <span
      aria-hidden="true"
      class={[
        "inline-flex shrink-0 items-center justify-center rounded-full font-display font-bold shadow-lip-avatar",
        avatar_size_class(@size),
        avatar_fill_class(@eliminated, @on_dark, @player_index),
        @class
      ]}
    >
      {@letter}
    </span>
    """
  end

  defp avatar_fill_class(true, true, _index), do: "bg-hero-out text-hero-ink shadow-none"

  defp avatar_fill_class(true, false, _index),
    do: "bg-sunken text-ink-subtle ring-2 ring-inset ring-line shadow-none"

  defp avatar_fill_class(false, _on_dark, index),
    do: ["text-on-player", avatar_color_class(index)]

  defp avatar_size_class("xs"), do: "size-6 text-xs"
  defp avatar_size_class("sm"), do: "size-8 text-sm"
  defp avatar_size_class("md"), do: "size-11 text-base"
  defp avatar_size_class("lg"), do: "size-14 text-xl"

  defp avatar_color_class(1), do: "bg-player-1"
  defp avatar_color_class(2), do: "bg-player-2"
  defp avatar_color_class(3), do: "bg-player-3"
  defp avatar_color_class(4), do: "bg-player-4"
  defp avatar_color_class(5), do: "bg-player-5"
  defp avatar_color_class(6), do: "bg-player-6"
  defp avatar_color_class(n) when is_integer(n), do: avatar_color_class(rem(abs(n - 1), 6) + 1)
  defp avatar_color_class(_), do: "bg-player-1"

  @doc """
  Renders an empty state container.
  """
  attr :icon, :string, default: nil
  attr :title, :string, required: true
  attr :class, :string, default: nil
  slot :illustration
  slot :inner_block
  slot :action

  def empty_state(assigns) do
    ~H"""
    <div class={["rounded-lg border-2 border-dashed border-line p-8 text-center", @class]}>
      <div :if={@illustration != []} class="mb-4 flex justify-center">
        {render_slot(@illustration)}
      </div>
      <div
        :if={@illustration == [] && @icon}
        class="mx-auto mb-4 flex size-12 items-center justify-center rounded-full bg-sunken text-ink-muted"
      >
        <.icon name={@icon} class="size-6" />
      </div>
      <h2 class="font-display text-xl font-bold text-ink">{@title}</h2>
      <p :if={@inner_block != []} class="mx-auto mt-2 max-w-md text-sm text-ink-muted">
        {render_slot(@inner_block)}
      </p>
      <div :if={@action != []} class="mt-6 flex justify-center">
        {render_slot(@action)}
      </div>
    </div>
    """
  end

  @doc """
  Renders a header with title.
  """
  attr :class, :string, default: nil

  slot :inner_block, required: true
  slot :subtitle
  slot :actions

  def header(assigns) do
    ~H"""
    <header class={[@actions != [] && "flex items-center justify-between gap-6", @class]}>
      <div>
        <h1 class="font-display text-2xl font-bold leading-8 text-ink">
          {render_slot(@inner_block)}
        </h1>
        <p :if={@subtitle != []} class="mt-2 text-sm leading-6 text-ink-muted">
          {render_slot(@subtitle)}
        </p>
      </div>
      <div class="flex-none">{render_slot(@actions)}</div>
    </header>
    """
  end

  @doc ~S"""
  Renders a table with generic styling.

  ## Examples

      <.table id="users" rows={@users}>
        <:col :let={user} label="id">{user.id}</:col>
        <:col :let={user} label="username">{user.username}</:col>
      </.table>
  """
  attr :id, :string, required: true
  attr :rows, :list, required: true
  attr :row_id, :any, default: nil, doc: "the function for generating the row id"
  attr :row_click, :any, default: nil, doc: "the function for handling phx-click on each row"

  attr :row_item, :any,
    default: &Function.identity/1,
    doc: "the function for mapping each row before calling the :col and :action slots"

  slot :col, required: true do
    attr :label, :string
  end

  slot :action, doc: "the slot for showing user actions in the last table column"

  def table(assigns) do
    assigns =
      with %{rows: %Phoenix.LiveView.LiveStream{}} <- assigns do
        assign(assigns, row_id: assigns.row_id || fn {id, _item} -> id end)
      end

    ~H"""
    <div class="overflow-y-auto px-4 sm:overflow-visible sm:px-0">
      <table class="mt-8 w-160 sm:w-full">
        <thead class="text-left text-sm leading-6 text-ink-subtle">
          <tr>
            <th :for={col <- @col} class="p-0 pb-4 pr-6 font-semibold">{col[:label]}</th>
            <th :if={@action != []} class="relative p-0 pb-4">
              <span class="sr-only">{gettext("Actions")}</span>
            </th>
          </tr>
        </thead>
        <tbody
          id={@id}
          phx-update={match?(%Phoenix.LiveView.LiveStream{}, @rows) && "stream"}
          class="relative divide-y divide-line border-t border-line text-sm leading-6 text-ink-muted"
        >
          <tr :for={row <- @rows} id={@row_id && @row_id.(row)} class="group hover:bg-sunken">
            <td
              :for={{col, i} <- Enum.with_index(@col)}
              phx-click={@row_click && @row_click.(row)}
              class={["relative p-0", @row_click && "hover:cursor-pointer"]}
            >
              <div class="block py-4 pr-6">
                <span class="absolute -inset-y-px right-0 -left-4 group-hover:bg-sunken sm:rounded-l-lg" />
                <span class={["relative", i == 0 && "font-semibold text-ink"]}>
                  {render_slot(col, @row_item.(row))}
                </span>
              </div>
            </td>
            <td :if={@action != []} class="relative w-14 p-0">
              <div class="relative whitespace-nowrap py-4 text-right text-sm font-semibold">
                <span class="absolute -inset-y-px -right-4 left-0 group-hover:bg-sunken sm:rounded-r-lg" />
                <span
                  :for={action <- @action}
                  class="relative ml-4 font-semibold leading-6 text-brand-ink hover:text-ink"
                >
                  {render_slot(action, @row_item.(row))}
                </span>
              </div>
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  @doc """
  Renders a data list.

  ## Examples

      <.list>
        <:item title="Title">{@post.title}</:item>
        <:item title="Views">{@post.views}</:item>
      </.list>
  """
  slot :item, required: true do
    attr :title, :string, required: true
  end

  def list(assigns) do
    ~H"""
    <div class="mt-12">
      <dl class="-my-4 divide-y divide-line">
        <div :for={item <- @item} class="flex gap-4 py-4 text-sm leading-6 sm:gap-8">
          <dt class="w-1/4 flex-none font-semibold text-ink-subtle">{item.title}</dt>
          <dd class="text-ink">{render_slot(item)}</dd>
        </div>
      </dl>
    </div>
    """
  end

  @doc """
  Renders a back navigation link.

  ## Examples

      <.back navigate={~p"/posts"}>Back to posts</.back>
  """
  attr :navigate, :any, required: true
  slot :inner_block, required: true

  def back(assigns) do
    ~H"""
    <div class="mt-12">
      <.link
        navigate={@navigate}
        class="inline-flex min-h-11 items-center gap-2 text-sm font-semibold leading-6 text-brand-ink hover:text-ink"
      >
        <.icon name="hero-arrow-left-solid" class="size-4" />
        {render_slot(@inner_block)}
      </.link>
    </div>
    """
  end

  @doc """
  Renders a [Heroicon](https://heroicons.com).

  Heroicons come in four styles – outline, solid, mini, and micro.
  By default, the outline style is used, but `-solid`, `-mini`, and `-micro`
  suffixes may be applied.
  """
  attr :name, :string, required: true
  attr :class, :string, default: nil

  def icon(%{name: "hero-" <> _} = assigns) do
    ~H"""
    <span class={[@name, @class]} />
    """
  end

  ## JS Commands

  def show(js \\ %JS{}, selector, display \\ "block") do
    JS.show(js,
      to: selector,
      display: display,
      time: 300,
      transition:
        {"transition-all transform ease-out duration-300 motion-reduce:transition-none",
         "opacity-0 motion-safe:translate-y-4 motion-safe:sm:translate-y-0 motion-safe:sm:scale-95",
         "opacity-100 motion-safe:translate-y-0 motion-safe:sm:scale-100"}
    )
  end

  def hide(js \\ %JS{}, selector) do
    JS.hide(js,
      to: selector,
      time: 200,
      transition:
        {"transition-all transform ease-in duration-200 motion-reduce:transition-none",
         "opacity-100 motion-safe:translate-y-0 motion-safe:sm:scale-100",
         "opacity-0 motion-safe:translate-y-4 motion-safe:sm:translate-y-0 motion-safe:sm:scale-95"}
    )
  end

  defp hide_flash(js, selector) do
    JS.hide(js,
      to: selector,
      time: 150,
      transition:
        {"motion-safe:transition-opacity ease-in duration-150", "opacity-100", "opacity-0"}
    )
  end

  def show_modal(js \\ %JS{}, id) when is_binary(id) do
    js
    |> show_modal_shell(id)
    |> JS.focus_first(to: "##{id}-content")
  end

  def hide_modal(id) when is_binary(id), do: hide_modal(%JS{}, id, nil)
  def hide_modal(%JS{} = js, id) when is_binary(id), do: hide_modal(js, id, nil)

  def hide_modal(id, focus_on_close) when is_binary(id),
    do: hide_modal(%JS{}, id, focus_on_close)

  def hide_modal(%JS{} = js, id, nil) when is_binary(id) do
    js
    |> hide_modal_shell(id)
    |> JS.pop_focus()
  end

  def hide_modal(%JS{} = js, id, target) when is_binary(id) and is_binary(target) do
    js
    |> hide_modal_shell(id)
    |> JS.focus(to: target)
  end

  # A sheet is shown as a flex column so its content, not the box, scrolls.
  defp sheet_show_js(id, nil),
    do: show_modal_shell(%JS{}, id, "flex") |> JS.focus_first(to: "##{id}-content")

  defp sheet_show_js(id, target), do: show_modal_shell(%JS{}, id, "flex") |> JS.focus(to: target)

  defp sheet_hide_js(id, nil),
    do: hide_modal_shell(%JS{}, id, sheet_unlock_selector(id)) |> JS.pop_focus()

  defp sheet_hide_js(id, target) do
    %JS{}
    |> hide_modal_shell(id, sheet_unlock_selector(id))
    |> JS.focus(to: "body:not(:has(#{other_open_sheet(id)})) #{target}")
  end

  # A sheet replaced by another in one patch must not steal focus or release the
  # scroll lock the incoming sheet already took: both commands only match when no
  # other sheet is open.
  defp sheet_unlock_selector(id), do: "body:not(:has(#{other_open_sheet(id)}))"

  # The incoming sheet is in the DOM, not yet shown, when the outgoing one's
  # `phx-remove` runs, so presence is the signal (every sheet renders open).
  defp other_open_sheet(id), do: "[data-bottom-sheet]:not(##{id})"

  defp show_modal_shell(js, id, display \\ "block") do
    js
    |> JS.show(to: "##{id}")
    |> JS.show(
      to: "##{id}-bg",
      time: 300,
      transition:
        {"transition-all transform ease-out duration-300 motion-reduce:transition-none",
         "opacity-0", "opacity-100"}
    )
    |> show("##{id}-container", display)
    |> JS.add_class("overflow-hidden", to: "body")
  end

  defp hide_modal_shell(js, id, unlock_selector \\ "body") do
    js
    |> JS.hide(
      to: "##{id}-bg",
      transition:
        {"transition-all transform ease-in duration-200 motion-reduce:transition-none",
         "opacity-100", "opacity-0"}
    )
    |> hide("##{id}-container")
    |> JS.hide(to: "##{id}", transition: {"block", "block", "hidden"})
    |> JS.remove_class("overflow-hidden", to: unlock_selector)
  end

  # Forka.Players.Player's changeset messages, marked here so gettext extraction finds them.
  @doc false
  def player_error_messages do
    [
      dgettext_noop("errors", "must have the @ sign and no spaces"),
      dgettext_noop("errors", "only letters, numbers, and underscores allowed"),
      dgettext_noop("errors", "did not change"),
      dgettext_noop("errors", "does not match password"),
      dgettext_noop("errors", "is not valid")
    ]
  end

  @doc """
  Translates an error message using gettext.
  """
  def translate_error({msg, opts}) do
    if count = opts[:count] do
      Gettext.dngettext(ForkaWeb.Gettext, "errors", msg, msg, count, opts)
    else
      Gettext.dgettext(ForkaWeb.Gettext, "errors", msg, opts)
    end
  end

  @doc """
  Translates the errors for a field from a keyword list of errors.
  """
  def translate_errors(errors, field) when is_list(errors) do
    for {^field, {msg, opts}} <- errors, do: translate_error({msg, opts})
  end

  @doc """
  Translates Backpex messages.
  """
  def translate_backpex({msg, opts}) do
    Enum.reduce(opts, msg, fn {key, value}, acc ->
      String.replace(acc, "%{#{key}}", to_string(value))
    end)
  end
end
