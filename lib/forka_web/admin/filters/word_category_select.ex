defmodule ForkaWeb.Admin.Filters.WordCategorySelect do
  @moduledoc false
  # Backpex filter for the admin words list (ADR 0002).
  # It reads the categories through the Words context instead of querying them.

  use Backpex.Filters.MultiSelect

  alias Forka.Words
  alias Forka.Words.Category

  @impl Backpex.Filter
  def label, do: "Category"

  @impl Backpex.Filters.Select
  def prompt, do: "Select category ..."

  @impl Backpex.Filters.Select
  def options(_assigns) do
    Enum.map(Words.list_categories(), fn %Category{} = category ->
      {"#{category.name} (#{category.language})", category.id}
    end)
  end
end
