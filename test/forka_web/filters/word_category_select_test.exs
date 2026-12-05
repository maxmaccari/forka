defmodule ForkaWeb.Filters.WordCategorySelectTest do
  use Forka.DataCase, async: true

  alias ForkaWeb.Filters.WordLanguageSelect, as: WordCategorySelect

  test "offers every category as a name and language label paired with its id" do
    animals = insert(:category, name: "Animals", language: "en")
    comida = insert(:category, name: "Comida", language: "pt")

    options = WordCategorySelect.options(%{})

    assert Enum.sort(options) ==
             Enum.sort([{"Animals (en)", animals.id}, {"Comida (pt)", comida.id}])
  end

  test "offers no options when there are no categories" do
    assert WordCategorySelect.options(%{}) == []
  end
end
