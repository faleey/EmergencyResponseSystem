defmodule EmergencyResponseWeb.AccountsLive do
  @moduledoc """
  For a board's admins: the personal logins of the command post, the device links of
  big screens and printouts, and the standby keys of laptops that keep a copy of the
  board (`EmergencyResponse.Accounts`, `EmergencyResponse.Standby`).

  New passwords and links are shown once, right after they were made: they are not kept
  in a readable form. Withdrawing a login or a link closes its open pages at once.
  """
  use EmergencyResponseWeb, :live_view

  alias EmergencyResponse.{Accounts, Boards}
  alias EmergencyResponse.Accounts.{Account, DeviceLink}
  alias EmergencyResponseWeb.{JoinLink, Labels}
  alias EmergencyResponseWeb.Plugs.RequirePin

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: gettext("Logins"),
       board: Boards.get(Boards.current()),
       revealed: nil,
       editing_id: nil
     )
     |> new_account_form()
     |> new_device_form()
     |> load()}
  end

  defp load(socket) do
    accounts = Accounts.list_accounts()
    {standby, devices} = Enum.split_with(Accounts.list_device_links(), &(&1.kind == "standby"))

    socket
    |> assign(accounts_count: length(accounts), devices_empty?: devices == [])
    |> stream(:accounts, accounts, reset: true)
    |> stream(:devices, devices, reset: true)
    |> stream(:standby_keys, standby, reset: true)
  end

  defp new_account_form(socket),
    do: assign(socket, account_form: to_form(Accounts.change_account(%Account{})))

  defp new_device_form(socket),
    do:
      assign(socket,
        device_form: to_form(Accounts.change_device_link()),
        standby_form: to_form(Accounts.change_device_link(), as: :standby)
      )

  ## Logins

  @impl true
  def handle_event("validate_account", %{"account" => params}, socket) do
    form = %Account{} |> Accounts.change_account(params) |> Map.put(:action, :validate)
    {:noreply, assign(socket, account_form: to_form(form))}
  end

  def handle_event("create_account", %{"account" => params}, socket) do
    as_admin(socket, fn admin ->
      case Accounts.create_account(params, admin.name) do
        {:ok, account, password} ->
          socket
          |> reveal(:password, account, password)
          |> new_account_form()
          |> load()

        {:error, changeset} ->
          assign(socket, account_form: to_form(changeset))
      end
    end)
  end

  def handle_event("reset_password", %{"id" => id}, socket) do
    with_other_account(socket, id, fn account, admin ->
      {:ok, account, password} = Accounts.reset_password(account, admin.name)
      RequirePin.disconnect(socket.assigns.board.code, account)
      socket |> reveal(:password, account, password) |> load()
    end)
  end

  def handle_event("set_role", %{"id" => id, "role" => role}, socket) do
    with_other_account(socket, id, fn account, admin ->
      account
      |> Accounts.update_account(%{"role" => role}, admin.name)
      |> done(socket)
    end)
  end

  def handle_event("set_active", %{"id" => id, "active" => active}, socket) do
    with_other_account(socket, id, fn account, admin ->
      result = Accounts.set_active(account, active == "true", admin.name)
      if match?({:ok, %{active: false}}, result), do: disconnect(socket, account)
      done(result, socket)
    end)
  end

  def handle_event("delete_account", %{"id" => id}, socket) do
    with_other_account(socket, id, fn account, admin ->
      result = Accounts.delete_account(account, admin.name)
      if match?({:ok, _}, result), do: disconnect(socket, account)
      done(result, socket)
    end)
  end

  def handle_event("edit_name", %{"id" => id}, socket),
    do: {:noreply, assign(socket, editing_id: parse_int(id)) |> load()}

  def handle_event("cancel_edit", _params, socket),
    do: {:noreply, assign(socket, editing_id: nil) |> load()}

  def handle_event("save_name", %{"account_id" => id, "name" => name}, socket) do
    as_admin(socket, fn admin ->
      case Accounts.get_account(parse_int(id)) do
        %Account{} = account ->
          account
          |> Accounts.update_account(%{"name" => name}, admin.name)
          |> done(assign(socket, editing_id: nil))

        nil ->
          load(socket)
      end
    end)
  end

  ## Device links

  def handle_event("create_device", %{"device_link" => params}, socket) do
    as_admin(socket, fn admin ->
      case Accounts.create_device_link(params, admin.name) do
        {:ok, link, token} ->
          url = url(~p"/device/#{socket.assigns.board.code <> "-" <> token}")

          socket
          |> assign(revealed: %{kind: :link, name: link.name, value: url, qr: JoinLink.qr(url)})
          |> new_device_form()
          |> load()

        {:error, changeset} ->
          assign(socket, device_form: to_form(changeset))
      end
    end)
  end

  def handle_event("create_standby", %{"standby" => params}, socket) do
    as_admin(socket, fn admin ->
      case Accounts.create_device_link(params, admin.name, "standby") do
        {:ok, link, token} ->
          socket
          |> assign(
            revealed: %{
              kind: :standby,
              name: link.name,
              url: url(~p"/"),
              value: socket.assigns.board.code <> "-" <> token
            }
          )
          |> new_device_form()
          |> load()

        {:error, changeset} ->
          assign(socket, standby_form: to_form(changeset, as: :standby))
      end
    end)
  end

  def handle_event("delete_device", %{"id" => id}, socket) do
    as_admin(socket, fn admin ->
      case Accounts.get_device_link(parse_int(id)) do
        %DeviceLink{} = link ->
          {:ok, _} = Accounts.delete_device_link(link, admin.name)
          disconnect(socket, link)
          load(socket)

        nil ->
          load(socket)
      end
    end)
  end

  def handle_event("hide_revealed", _params, socket),
    do: {:noreply, assign(socket, revealed: nil)}

  ## Helpers

  # Every action checks again that the page's login is still an active admin: it may
  # have been changed by another admin while the page was open.
  defp as_admin(socket, fun) do
    case Accounts.get_account(socket.assigns.account.id) do
      %Account{active: true, role: "admin"} = admin -> {:noreply, fun.(admin)}
      _ -> {:noreply, redirect(socket, to: ~p"/")}
    end
  end

  # One's own login is changed on /account, so that nobody locks themselves out here.
  defp with_other_account(socket, id, fun) do
    as_admin(socket, fn admin ->
      case Accounts.get_account(parse_int(id)) do
        %Account{id: own} when own == admin.id -> socket
        %Account{} = account -> fun.(account, admin)
        nil -> load(socket)
      end
    end)
  end

  defp done({:ok, _}, socket), do: load(socket)

  defp done({:error, :last_admin}, socket) do
    socket
    |> put_flash(:error, gettext("The board needs at least one active admin."))
    |> load()
  end

  defp done({:error, %Ecto.Changeset{}}, socket),
    do: socket |> put_flash(:error, gettext("Could not save.")) |> load()

  defp reveal(socket, kind, account, value),
    do:
      assign(socket,
        revealed: %{kind: kind, name: account.name, username: account.username, value: value}
      )

  defp disconnect(socket, account_or_link),
    do: RequirePin.disconnect(socket.assigns.board.code, account_or_link)

  defp parse_int(id) when is_integer(id), do: id

  defp parse_int(id) do
    case Integer.parse(to_string(id)) do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp role_options, do: Enum.map(Account.roles(), &{Labels.role(&1), &1})
end
