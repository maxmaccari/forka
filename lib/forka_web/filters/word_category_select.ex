defmodule ForkaWeb.Filters.WordLanguageSelect do
  @moduledoc false
  use Backpex.Filters.MultiSelect

  alias Forka.Repo
  alias Forka.Words.Category

  @impl Backpex.Filter
  def label, do: "Category"

  @impl Backpex.Filters.Select
  def prompt, do: "Select category ..."

  @impl Backpex.Filters.Select
  def options(_assigns) do
    query =
      from c in Category,
        select: {fragment("? || ' (' || ? || ')'", c.name, c.language), c.id}

    # Here before the check existed; removed in the cleanup ticket.
    # credo:disable-for-next-line Forka.Checks.BannedCalls
    Repo.all(query)
  end
end
