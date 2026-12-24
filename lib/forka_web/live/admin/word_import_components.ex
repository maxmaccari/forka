defmodule ForkaWeb.Admin.WordImportComponents do
  @moduledoc "The pieces and the pt-BR messages of the word import screen."
  use Phoenix.Component
  use Gettext, backend: ForkaWeb.Gettext
  use ForkaWeb, :verified_routes

  import ForkaWeb.CoreComponents

  @nothing_yet "Nada muda até você confirmar."

  @reasons %{
    duplicate: "a palavra já existe ou se repete no arquivo.",
    blank: "falta o nome da palavra.",
    characters: "a palavra só pode ter letras, espaços e hifens.",
    separators: "a palavra só pode ter um espaço ou hífen por vez, entre letras.",
    hint_long: "a dica passa de 120 caracteres.",
    category_blank: "falta a categoria.",
    category_short: "a categoria precisa de 2 letras ou mais.",
    category_long: "a categoria passa de 255 caracteres.",
    quotes: "as aspas não fecham na mesma linha.",
    line_long: "a linha é longa demais.",
    extra_fields: "há colunas a mais. Ponha entre aspas o texto que tem vírgula."
  }

  attr :step, :integer, required: true
  slot :inner_block, required: true, doc: "the step's title"

  def step_title(assigns) do
    ~H"""
    <div class="min-w-0">
      <p class="text-xs font-extrabold uppercase tracking-wide text-ink-muted">
        Importar palavras · passo {@step} de 3
      </p>
      <h1 class="mt-1 font-display text-3xl font-bold text-ink">{render_slot(@inner_block)}</h1>
    </div>
    """
  end

  attr :report, :map, required: true

  def stats(assigns) do
    ~H"""
    <ul class="grid gap-4 sm:grid-cols-3">
      <li
        :for={
          {id, value, label, hint, ink} <- [
            {"new", @report.new, "Novas", "Entram no jogo", "text-success-ink"},
            {"duplicate", @report.duplicate, "Repetidas", "Já existem, ficam de fora",
             "text-warning-ink"},
            {"invalid", @report.invalid, "Com erro", "Corrija no arquivo", "text-danger-ink"}
          ]
        }
        id={"count-#{id}"}
        class="flex items-center gap-4 rounded-lg bg-surface p-4 shadow-2 dark:shadow-none"
      >
        <span class={["font-display text-4xl font-bold tabular-nums", ink]}>{value}</span>
        <span class="flex flex-col">
          <strong class="text-ink">{label}</strong>
          <span class="text-sm text-ink-subtle">{hint}</span>
        </span>
      </li>
    </ul>
    """
  end

  attr :groups, Phoenix.LiveView.LiveStream, required: true

  def groups_table(assigns) do
    ~H"""
    <.card id="import-groups" padding="responsive" class="min-w-0 wrap-break-word lg:col-span-2">
      <:title>Por categoria e idioma</:title>
      <table class="w-full text-left text-xs sm:text-base">
        <thead class="text-xs text-ink-muted sm:text-sm">
          <tr>
            <th scope="col" class="py-2 pr-1 sm:pr-2">Categoria</th>
            <th scope="col" class="px-1 sm:px-2">Idioma</th>
            <th :for={label <- ~w(Novas Repetidas Erros)} scope="col" class="pl-1 text-right sm:pl-2">
              {label}
            </th>
          </tr>
        </thead>
        <tbody id="import-groups-list" phx-update="stream">
          <tr :for={{id, row} <- @groups} id={id} class="border-t border-line">
            <th scope="row" class="wrap-anywhere py-2 pr-1 font-extrabold sm:pr-2">
              {dash(row.category)}
              <span :if={row.new_category?} class="mt-0.5 block text-xs font-normal text-ink-subtle">
                "{row.category}" ({language(row.language)}) é uma categoria nova: ela é criada junto com as palavras.
              </span>
            </th>
            <td class="px-1 sm:px-2">{language(row.language)}</td>
            <td
              :for={n <- [row.new, row.duplicate, row.invalid]}
              class="pl-1 text-right tabular-nums sm:pl-2"
            >
              {n}
            </td>
          </tr>
        </tbody>
      </table>
    </.card>
    """
  end

  attr :left_out, :list, required: true
  attr :limit, :integer, required: true, doc: "how many rows show before \"Mostrar mais\""

  def left_out_card(assigns) do
    # Errors first: they are what the admin can fix.
    {duplicates, errors} = Enum.split_with(assigns.left_out, &(&1.reason == :duplicate))
    shown = Enum.take(errors, assigns.limit)

    assigns =
      assign(assigns, :lists, [
        {"error-rows", "Linhas com erro", shown, "bg-danger-soft text-danger-ink"},
        {"duplicate-rows", "Linhas repetidas",
         Enum.take(duplicates, assigns.limit - length(shown)), "bg-warning-soft text-warning-ink"}
      ])

    ~H"""
    <.card id="left-out">
      <:title>Linhas que ficam de fora</:title>
      <p :if={@left_out == []} class="text-ink-muted">Nenhuma: todas as linhas entram.</p>
      <section :for={{id, title, rows, tone} <- @lists} :if={rows != []} id={id} class="mt-3">
        <h3 class="font-bold text-ink">{title}</h3>
        <ul class="mt-2 flex flex-col gap-2">
          <li :for={row <- rows} class={["wrap-anywhere rounded-sm p-3 text-sm", tone]}>
            <strong>{line_label(row)}:</strong>
            {reason(row)}
            <span class="block font-mono text-xs">{row.raw}</span>
          </li>
        </ul>
      </section>
      <.button :if={length(@left_out) > @limit} id="show-more" variant="link" phx-click="show_more">
        Mostrar mais linhas
      </.button>
      <p class="mt-3 text-sm text-ink-subtle">
        Repetidas ignoram acentos e maiúsculas no mesmo idioma.
      </p>
    </.card>
    """
  end

  attr :report, :map, required: true
  attr :groups, Phoenix.LiveView.LiveStream, required: true
  attr :hidden, :integer, required: true, doc: "rows left out that the screen doesn't show yet"

  def result_card(assigns) do
    ~H"""
    <section
      id="import-result"
      role="status"
      class="flex flex-col gap-4 rounded-lg bg-surface p-4 shadow-2 dark:shadow-none sm:p-6"
    >
      <div class="flex items-center gap-4">
        <span class="grid size-12 shrink-0 place-items-center rounded-full bg-success-soft text-success-ink">
          <.icon name="hero-check" class="size-6" />
        </span>
        <.step_title step={3}>
          {count(@report.new, "palavra importada", "palavras importadas")}
        </.step_title>
      </div>
      <p>Já aparecem nas salas novas.</p>
      <ul id="import-result-groups" phx-update="stream">
        <li
          :for={{id, row} <- @groups}
          id={id}
          class="flex items-center gap-2 border-t border-line py-2 sm:gap-3"
        >
          <span class="min-w-0 grow wrap-anywhere font-extrabold text-ink">{row.category}</span>
          <span class="shrink-0 text-sm text-ink-subtle">{language(row.language)}</span>
          <.badge tone="success" class="shrink-0">+{row.new}</.badge>
          <span class="shrink-0 whitespace-nowrap text-right text-sm tabular-nums text-ink-subtle">
            {row.total} no total
          </span>
        </li>
      </ul>
      <div class="flex flex-wrap gap-3">
        <.button href={~p"/admin/words"}>Voltar para as palavras</.button>
        <.button :if={@hidden > 0} id="show-left-out" variant="secondary" phx-click="show_left_out">
          {left_out_label(@hidden)}
        </.button>
      </div>
    </section>
    """
  end

  attr :form, Phoenix.HTML.Form, required: true
  attr :upload, Phoenix.LiveView.UploadConfig, required: true
  attr :title, :string, required: true
  attr :error, :string, default: nil, doc: "why the last file was refused"

  def file_panel(assigns) do
    entry_errors = Enum.flat_map(assigns.upload.entries, &upload_errors(assigns.upload, &1))

    assigns =
      assign(assigns, :errors, List.wrap(assigns.error) ++ Enum.map(entry_errors, &file_error/1))

    ~H"""
    <.card id="file-panel">
      <:title>{@title}</:title>
      <.form
        for={@form}
        id="import-form"
        phx-change="select_file"
        phx-hook="EmptyCsvUpload"
        class="flex flex-col gap-3"
      >
        <label
          for={@upload.ref}
          phx-drop-target={@upload.ref}
          class="flex cursor-pointer flex-col items-center gap-2 rounded-md border-2 border-dashed border-line-strong bg-sunken px-4 py-8 text-center focus-within:ring-2 focus-within:ring-brand-ink"
        >
          <.icon name="hero-arrow-up-tray" class="size-8 text-ink-muted" />
          <span class="font-extrabold text-ink">Solte o CSV aqui ou escolha um arquivo</span>
          <span class="text-sm text-ink-subtle">Até 2 MB · UTF-8</span>
          <.live_file_input upload={@upload} class="sr-only" />
        </label>
        <.alert :for={error <- @errors} tone="danger" role="alert">{error}</.alert>
      </.form>
      <p class="mt-3 text-sm text-ink-subtle">Colunas obrigatórias (em qualquer ordem):</p>
      <code class="mt-2 block wrap-anywhere rounded-sm bg-sunken p-3 text-xs">category,language,name,hint</code>
      <p class="mt-3 text-sm text-ink-subtle">A dica é opcional.</p>
    </.card>
    """
  end

  def lines(report),
    do: count(report.new + report.duplicate + report.invalid, "linha", "linhas")

  def count(1, one, _many), do: "1 #{one}"
  def count(number, _one, many), do: "#{number} #{many}"

  def summary(%{new: 0, duplicate: 0}), do: "Nenhuma linha pode entrar. Nada para importar."

  def summary(%{new: 0, duplicate: duplicates, invalid: invalid})
      when duplicates > 0 and invalid > 0,
      do: "Há linhas repetidas e linhas com erro. Nada para importar."

  def summary(%{new: 0}), do: "As palavras deste arquivo já existem. Nada para importar."
  def summary(%{left_out: []}), do: @nothing_yet
  def summary(%{left_out: [_]}), do: "1 linha repetida ou com erro não entra. #{@nothing_yet}"

  def summary(%{left_out: rows}),
    do: "As #{length(rows)} linhas repetidas ou com erro não entram. #{@nothing_yet}"

  defp left_out_label(1), do: "Ver a linha que ficou de fora"
  defp left_out_label(number), do: "Ver as #{number} que ficaram de fora"

  def file_error(:too_large), do: "O arquivo passa de 2 MB. Divida em arquivos menores."
  def file_error(:not_accepted), do: "Escolha um arquivo .csv."
  def file_error(:not_utf8), do: "O arquivo não está em UTF-8. Salve de novo como CSV UTF-8."

  def file_error({:missing_columns, columns}) do
    "Colunas que faltam: #{Enum.join(columns, ", ")}. A primeira linha tem category, language, name e hint, separadas por vírgula."
  end

  def file_error(_other), do: "Não deu para ler o arquivo. Tente de novo."

  defp line_label(%{line: line, last_line: line}), do: gettext("Line %{line}", line: line)

  defp line_label(%{line: first, last_line: last}),
    do: gettext("Lines %{first} to %{last}", first: first, last: last)

  defp reason(%{reason: :language, language: ""}), do: "falta o idioma. Use pt ou en."

  defp reason(%{reason: :language, language: language}),
    do: ~s|idioma "#{language}" não existe. Use pt ou en.|

  defp reason(%{reason: reason}), do: Map.fetch!(@reasons, reason)

  defp language(language), do: language |> dash() |> String.upcase()
  defp dash(""), do: "—"
  defp dash(text), do: text
end
