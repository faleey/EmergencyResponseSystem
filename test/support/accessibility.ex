defmodule EmergencyResponse.Accessibility do
  @moduledoc """
  What a screen reader needs and a test can see in the HTML: every button, link and field
  has a name, ids are unique, and what refers to an id finds it. It does not see colours
  or whether a name makes sense.
  """

  import ExUnit.Assertions

  @fields "input:not([type=hidden]):not([type=submit]), select, textarea"

  @doc "Fails with a list of what is missing in `html`, a page or a part of one."
  def assert_accessible(html, context \\ "page") do
    document = LazyHTML.from_document(html)
    ids = document |> LazyHTML.query("[id]") |> LazyHTML.attribute("id")

    problems =
      duplicates(ids) ++
        dangling(document, MapSet.new(ids)) ++
        unnamed(document, "button, a[href], summary", &(name(&1) != "")) ++
        unnamed(document, @fields, &field_named?(&1, document)) ++
        unnamed(document, "[role=dialog], [role=group], nav", &labelled?/1) ++
        unnamed(document, "img", &(attribute(&1, "alt") != nil)) ++
        headings(document)

    assert problems == [], "#{context}:\n" <> Enum.map_join(problems, "\n", &"  #{&1}")
    html
  end

  defp duplicates(ids), do: for(id <- Enum.uniq(ids -- Enum.uniq(ids)), do: "id twice: #{id}")

  defp dangling(document, ids) do
    for attribute <- ~w(aria-labelledby aria-describedby aria-controls for),
        value <- document |> LazyHTML.query("[#{attribute}]") |> LazyHTML.attribute(attribute),
        id <- String.split(value),
        id not in ids,
        do: "#{attribute} without its element: #{id}"
  end

  defp unnamed(document, selector, named?) do
    for element <- LazyHTML.query(document, selector), not named?.(element) do
      "without a name: #{element |> LazyHTML.to_html() |> String.slice(0, 160)}"
    end
  end

  defp headings(document) do
    case document |> LazyHTML.query("h1") |> Enum.count() do
      1 -> []
      count -> ["#{count} h1 instead of one"]
    end
  end

  # A title is a name of last resort: touch screens do not show it and not every screen
  # reader says it.
  defp name(element) do
    case attribute(element, "aria-label") do
      nil -> element |> LazyHTML.text() |> String.trim()
      label -> String.trim(label)
    end
  end

  # A placeholder is no name: it is gone as soon as something is typed.
  defp field_named?(element, document) do
    id = attribute(element, "id")

    labelled?(element) or
      (id != nil and
         document |> LazyHTML.query(~s(label[for="#{id}"])) |> LazyHTML.text() |> String.trim() !=
           "") or
      wrapped?(element, document)
  end

  # Inside its label: <label>Name <input></label>.
  defp wrapped?(element, document) do
    html = LazyHTML.to_html(element)

    document
    |> LazyHTML.query("label")
    |> Enum.any?(&(String.contains?(LazyHTML.to_html(&1), html) and name(&1) != ""))
  end

  defp labelled?(element),
    do: attribute(element, "aria-label") != nil or attribute(element, "aria-labelledby") != nil

  defp attribute(element, name), do: element |> LazyHTML.attribute(name) |> List.first()
end
