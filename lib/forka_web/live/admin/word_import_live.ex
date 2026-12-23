defmodule ForkaWeb.Admin.WordImportLive do
  @moduledoc "Admin CSV upload, preview and confirmation."
  use ForkaWeb, :live_view

  import ForkaWeb.Admin.WordImportComponents

  alias Forka.Words

  @max_file_size 2 * 1024 * 1024
  @left_out_page 100

  @impl true
  def mount(_params, _session, socket) do
    Gettext.put_locale(ForkaWeb.Gettext, "pt_BR")

    {:ok,
     socket
     |> assign(:page_title, "Importar palavras")
     |> assign(:form, to_form(%{}))
     |> stream_configure(:groups, dom_id: &group_dom_id("group", &1))
     |> stream_configure(:added_groups, dom_id: &group_dom_id("added-group", &1))
     |> allow_upload(:csv,
       accept: ~w(.csv text/csv),
       max_file_size: @max_file_size,
       auto_upload: true,
       progress: &handle_progress/3
     )
     |> start_again()}
  end

  defp start_again(socket, assigns \\ []) do
    step = Keyword.get(assigns, :step, :upload)
    report = Keyword.get(assigns, :report)
    groups = if step == :preview && report, do: report.groups, else: []
    added = if step == :result && report, do: Enum.filter(report.groups, &(&1.new > 0)), else: []

    socket
    |> assign(step: :upload, file: nil, file_error: nil, report: nil)
    |> assign(show_left_out?: true, left_out_limit: @left_out_page)
    |> assign(:revision, Integer.to_string(System.unique_integer()))
    |> assign(assigns)
    |> stream(:groups, groups, reset: true)
    |> stream(:added_groups, added, reset: true)
  end

  defp group_dom_id(prefix, group) do
    key = "#{String.downcase(group.language)}\0#{String.downcase(group.category)}"
    "#{prefix}-#{Base.url_encode64(key, padding: false)}"
  end

  # The path is LiveView's own temporary file, never the client's name.
  # sobelow_skip ["Traversal.FileModule"]
  defp handle_progress(:csv, %{done?: true} = entry, socket) do
    result = consume_uploaded_entry(socket, entry, fn %{path: path} -> {:ok, File.read(path)} end)

    case result do
      {:ok, content} -> {:noreply, preview(socket, {entry.client_name, content})}
      {:error, reason} -> {:noreply, assign(socket, :file_error, file_error(reason))}
    end
  end

  defp handle_progress(:csv, _entry, socket), do: {:noreply, socket}

  defp preview(socket, {_name, content} = file) do
    case Words.preview_import(socket.assigns.current_scope, content) do
      {:ok, report} -> start_again(socket, step: :preview, file: file, report: report)
      {:error, reason} -> assign(socket, :file_error, file_error(reason))
    end
  end

  @impl true
  def handle_event("select_file", _, socket), do: {:noreply, assign(socket, file_error: nil)}
  def handle_event("change_file", _, socket), do: {:noreply, start_again(socket)}

  def handle_event("empty_file", _, socket) do
    socket =
      Enum.reduce(socket.assigns.uploads.csv.entries, socket, fn entry, acc ->
        cancel_upload(acc, :csv, entry.ref)
      end)

    {:noreply, preview(socket, {"", ""})}
  end

  def handle_event("confirm", %{"revision" => revision}, socket) do
    case socket.assigns do
      %{step: :preview, revision: ^revision} -> confirm(socket)
      _ -> {:noreply, socket}
    end
  end

  def handle_event("confirm", _params, socket), do: {:noreply, socket}

  def handle_event("show_left_out", _, socket),
    do: {:noreply, assign(socket, :show_left_out?, true)}

  def handle_event("show_more", _, socket),
    do: {:noreply, update(socket, :left_out_limit, &(&1 + @left_out_page))}

  defp confirm(socket) do
    %{current_scope: scope, file: {_name, content} = file} = socket.assigns

    case Words.import_file(scope, content, socket.assigns.report) do
      {:ok, report} ->
        {:noreply, start_again(socket, step: :result, report: report, show_left_out?: false)}

      {:error, {:preview_changed, report}} ->
        {:noreply,
         start_again(socket,
           step: :preview,
           file: file,
           report: report,
           file_error: "A prévia mudou. Confira os totais antes de importar."
         )}

      {:error, _reason} ->
        {:noreply,
         start_again(socket, file_error: "Não deu para importar. Escolha o arquivo de novo.")}
    end
  end

  @impl true
  def render(%{step: :preview} = assigns) do
    ~H"""
    <div class="flex flex-col gap-6">
      <div class="flex flex-wrap items-end justify-between gap-4">
        <div class="min-w-0">
          <.step_title step={2}>Confira antes de importar</.step_title>
          <p id="import-file" class="mt-1 wrap-break-word text-sm text-ink-subtle">
            {elem(@file, 0)} · {lines(@report)} · colunas: category, language, name, hint
          </p>
        </div>
        <.button id="change-file" variant="link" phx-click="change_file">Trocar arquivo</.button>
      </div>

      <.alert :if={@file_error} tone="danger" role="alert">{@file_error}</.alert>
      <.stats report={@report} />

      <div class="grid items-start gap-6 lg:grid-cols-3">
        <.groups_table groups={@streams.groups} />
        <.left_out_card left_out={@report.left_out} limit={@left_out_limit} />
      </div>

      <div class="flex flex-wrap items-center justify-end gap-3">
        <p id="import-summary" class="grow text-sm text-ink-subtle">{summary(@report)}</p>
        <.button variant="secondary" href={~p"/admin/words"}>Cancelar</.button>
        <.button
          id="confirm-import"
          phx-click="confirm"
          phx-value-revision={@revision}
          phx-disable-with="Importando…"
          disabled={@report.new == 0}
          aria-describedby="import-summary"
        >
          Importar {count(@report.new, "palavra", "palavras")}
        </.button>
      </div>
    </div>
    """
  end

  def render(%{step: :result} = assigns) do
    ~H"""
    <div class="grid items-start gap-6 lg:grid-cols-3">
      <div class="flex flex-col gap-6 lg:col-span-2">
        <.result_card
          report={@report}
          groups={@streams.added_groups}
          hidden={if(@show_left_out?, do: 0, else: length(@report.left_out))}
        />
        <.left_out_card
          :if={@show_left_out? and @report.left_out != []}
          left_out={@report.left_out}
          limit={@left_out_limit}
        />
      </div>
      <.file_panel
        form={@form}
        upload={@uploads.csv}
        error={@file_error}
        title="Importar outro arquivo"
      />
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div class="mx-auto flex max-w-md flex-col gap-6">
      <.step_title step={1}>Importar palavras</.step_title>
      <.file_panel form={@form} upload={@uploads.csv} error={@file_error} title="Escolha o arquivo" />
    </div>
    """
  end
end
