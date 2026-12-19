defmodule EmergencyResponseWeb.AccountController do
  @moduledoc """
  One's own login (name, role, new password), and the first admin of a board from
  before personal logins, created once with the board password.
  """
  use EmergencyResponseWeb, :controller

  alias EmergencyResponse.{Accounts, Boards}
  alias EmergencyResponseWeb.OpenController
  alias EmergencyResponseWeb.Plugs.RequirePin

  def show(conn, _params) do
    {:account, account} = conn.assigns.access
    render(conn, :show, account: account, error: nil)
  end

  def change_password(conn, params) do
    {:account, account} = conn.assigns.access

    case Accounts.change_password(account, text(params["current"]), text(params["new"])) do
      {:ok, account} ->
        board = Boards.get(Boards.current())
        # The other devices of the account; this one stays logged in with the new key.
        RequirePin.disconnect(board.code, account)

        conn
        |> configure_session(renew: true)
        |> RequirePin.log_in(board, account)
        |> put_flash(:info, gettext("Password changed. Your other devices have been logged out."))
        |> redirect(to: ~p"/account")

      {:error, :wrong_password} ->
        render(conn, :show, account: account, error: gettext("The current password is wrong."))

      {:error, :weak_password} ->
        render(conn, :show, account: account, error: OpenController.password_error())
    end
  end

  def setup(conn, _params), do: render(conn, :setup, error: nil, name: "", username: "")

  def create_admin(conn, params) do
    attrs = %{"name" => text(params["name"]), "username" => text(params["username"])}

    case Accounts.create_first_admin(attrs, text(params["password"])) do
      {:ok, account} ->
        conn
        |> configure_session(renew: true)
        |> RequirePin.log_in(Boards.get(Boards.current()), account)
        |> put_flash(:info, gettext("Your login is ready. Now create the logins of the others."))
        |> redirect(to: ~p"/accounts")

      {:error, :exists} ->
        conn |> configure_session(drop: true) |> redirect(to: ~p"/login")

      {:error, :weak_password} ->
        setup_form(conn, OpenController.password_error(), attrs)

      {:error, %Ecto.Changeset{}} ->
        setup_form(conn, OpenController.admin_error(), attrs)
    end
  end

  defp setup_form(conn, error, attrs),
    do: render(conn, :setup, error: error, name: attrs["name"], username: attrs["username"])

  defp text(value) when is_binary(value), do: value
  defp text(_), do: ""
end
