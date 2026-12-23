defmodule ForkaWeb.Admin.WordLive do
  alias Forka.Words
  alias Forka.Words.Word

  use Backpex.LiveResource,
    adapter_config: [
      schema: Word,
      repo: Forka.Repo,
      update_changeset: &Words.change_word/3,
      create_changeset: &Words.change_word/3
    ],
    pubsub: [
      server: Forka.PubSub,
      topic: "words"
    ]

  @impl Backpex.LiveResource
  def layout(_assigns), do: {ForkaWeb.Layouts, :admin}

  @impl Backpex.LiveResource
  def singular_name, do: "Word"

  @impl Backpex.LiveResource
  def plural_name, do: "Words"

  @impl Backpex.LiveResource
  def fields do
    [
      text: %{
        module: Backpex.Fields.Text,
        label: "Text",
        searchable: true
      },
      category: %{
        module: Backpex.Fields.BelongsTo,
        label: "Category",
        display_field: :name,
        prompt: "Select a category",
        live_resource: ForkaWeb.Admin.CategoryLive
      },
      hint: %{
        module: Backpex.Fields.Text,
        label: "Hint",
        searchable: true
      }
    ]
  end

  @impl Backpex.LiveResource
  def filters do
    [
      category_id: %{
        module: ForkaWeb.Admin.Filters.WordCategorySelect,
        label: "Category"
      }
    ]
  end
end
