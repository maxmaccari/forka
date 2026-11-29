defmodule Forka.Checks.BannedCalls do
  @moduledoc """
  Calls this project has decided against. Each message says what to do instead.
  """

  use Credo.Check,
    base_priority: :high,
    category: :warning,
    explanations: [
      check: """
      Calls the architecture guide rules out (docs/architecture.md):

        * `GenServer.call/3` or `Task.await/2` with `:infinity`: a stuck callee hangs the caller forever.
        * `:global`: the app runs on one node; names go through `Registry`.
        * `Process.sleep/1` and `:timer.sleep/1` in tests: they are slow and flaky.
        * `Repo` in web code: LiveViews, controllers and components call a Context.

      An existing call that stays for now carries
      `# credo:disable-for-next-line Forka.Checks.BannedCalls` and the reason.
      """
    ]

  @infinity "Give the call a real timeout (the default is 5 seconds) and handle the exit, or make the slow work async and reply later."
  @global "Forka runs on one node: register and look up the process with `Registry` (docs/architecture.md, Processes)."
  @sleep "Wait for the real condition: `assert_receive`, a monitor with `assert_receive {:DOWN, ...}`, or `render_async/1`."
  @repo "Web code calls a public Context function, passing the Scope. Add or extend one instead of calling `Repo`."

  @doc false
  @impl Credo.Check
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)
    kind = file_kind(source_file.filename)

    Credo.Code.prewalk(source_file, &traverse(&1, &2, kind, issue_meta))
  end

  defp file_kind(filename) do
    cond do
      String.starts_with?(filename, "test/") -> :test
      String.contains?(filename, "_web/") -> :web
      true -> :lib
    end
  end

  defp traverse(
         {{:., meta, [{:__aliases__, _, [module]}, :call]}, _, [_, _, :infinity]} = ast,
         issues,
         _kind,
         issue_meta
       )
       when module in [:GenServer, :Task] do
    {ast,
     [
       issue(
         issue_meta,
         meta,
         "#{module}.call",
         "`#{module}.call/3` with `:infinity`. " <> @infinity
       )
       | issues
     ]}
  end

  defp traverse(
         {{:., meta, [{:__aliases__, _, [:Task]}, :await]}, _, [_, :infinity]} = ast,
         issues,
         _kind,
         issue_meta
       ) do
    {ast,
     [
       issue(issue_meta, meta, "Task.await", "`Task.await/2` with `:infinity`. " <> @infinity)
       | issues
     ]}
  end

  defp traverse({{:., meta, [:global, function]}, _, _args} = ast, issues, _kind, issue_meta) do
    {ast,
     [
       issue(issue_meta, meta, ":global.#{function}", "`:global.#{function}`. " <> @global)
       | issues
     ]}
  end

  defp traverse(
         {{:., meta, [{:__aliases__, _, [:Process]}, :sleep]}, _, _args} = ast,
         issues,
         :test,
         issue_meta
       ) do
    {ast,
     [
       issue(issue_meta, meta, "Process.sleep", "`Process.sleep/1` in a test. " <> @sleep)
       | issues
     ]}
  end

  defp traverse({{:., meta, [:timer, :sleep]}, _, _args} = ast, issues, :test, issue_meta) do
    {ast,
     [issue(issue_meta, meta, ":timer.sleep", "`:timer.sleep/1` in a test. " <> @sleep) | issues]}
  end

  defp traverse(
         {{:., meta, [{:__aliases__, _, aliases}, function]}, _, _args} = ast,
         issues,
         :web,
         issue_meta
       ) do
    if List.last(aliases) == :Repo do
      {ast,
       [
         issue(issue_meta, meta, "Repo.#{function}", "`Repo.#{function}` in web code. " <> @repo)
         | issues
       ]}
    else
      {ast, issues}
    end
  end

  defp traverse(ast, issues, _kind, _issue_meta), do: {ast, issues}

  defp issue(issue_meta, meta, trigger, message) do
    format_issue(issue_meta, message: message, trigger: trigger, line_no: meta[:line])
  end
end
