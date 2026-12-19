defmodule EmergencyResponseWeb.AccountHTML do
  @moduledoc "One's own login, and the first admin of a board from before personal logins."
  use EmergencyResponseWeb, :html

  embed_templates "account_html/*"

  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :type, :string, default: "text"
  attr :value, :string, default: nil
  attr :rest, :global, include: ~w(autocomplete autocapitalize maxlength minlength autofocus)

  @doc "A large text field of these forms."
  def field(assigns) do
    ~H"""
    <label class="block space-y-1">
      <span class="text-sm font-semibold">{@label}</span>
      <input
        id={@id}
        type={@type}
        name={@name}
        value={@value}
        required
        class="w-full rounded-lg border border-base-300 bg-base-200 px-4 py-3 text-lg focus:outline-none focus:ring-2 focus:ring-red-600"
        {@rest}
      />
    </label>
    """
  end
end
