defmodule EmergencyResponseWeb.OpenHTML do
  @moduledoc "Pages for opening a board and for its access data."
  use EmergencyResponseWeb, :html

  embed_templates "open_html/*"

  @doc "The code in two groups, as it is read out on the phone."
  def grouped(<<first::binary-size(3), second::binary>>), do: first <> " " <> second
end
