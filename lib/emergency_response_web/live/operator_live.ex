defmodule EmergencyResponseWeb.OperatorLive do
  @moduledoc """
  For the server's operator: all boards with their last change, size and backups.
  Opens a board with its first admin, gives a board's admin a new password,
  deactivates a board or activates it again, and deletes a deactivated board with all
  its copies.

  New passwords are shown once, as on a board's own login page (`AccountsLive`).
  """
  use EmergencyResponseWeb, :live_view

  alias EmergencyResponse.{Accounts, Backup, Boards, Offsite}
  alias EmergencyResponse.Accounts.Account
  alias EmergencyResponseWeb.{Labels, OpenController}
  alias EmergencyResponseWeb.Plugs.RequirePin

  @operator "Server operator"
  @refresh :timer.seconds(30)

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: :timer.send_interval(@refresh, :refresh)

    {:ok,
     socket
     |> assign(
       page_title: gettext("Server operator"),
       query: "",
       revealed: nil,
       access_code: nil,
       delete_code: nil,
       delete_error: nil,
       offsite?: Offsite.enabled?(),
       board_form: board_form(%{})
     )
     |> load()}
  end

  defp board_form(params, errors \\ []),
    do: to_form(params, as: :board, errors: errors)

  defp load(socket) do
    boards = Enum.map(Boards.list(), &row/1)
    query = socket.assigns.query |> String.trim() |> String.downcase()

    shown =
      boards
      |> Enum.filter(
        &(query == "" or String.contains?(String.downcase(&1.name), query) or
            String.contains?(&1.code, query))
      )
      |> Enum.sort_by(&{!&1.active, -(&1.changed || 0), &1.name})

    socket
    |> assign(
      total: length(boards),
      active: Enum.count(boards, & &1.active),
      recent: Enum.count(boards, &(&1.changed && &1.changed > System.os_time(:second) - 86_400)),
      failing: Enum.count(boards, &(&1.active and (&1.backup.error || &1.backup.offsite_error))),
      shown_empty?: shown == []
    )
    |> stream(:boards, shown, reset: true)
  end

  defp row(board) do
    %{
      id: board.code,
      code: board.code,
      name: board.name,
      active: board.active,
      changed: Boards.last_change(board.code),
      size: Boards.size(board.code),
      backup: Backup.status(board.code)
    }
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, load(socket)}

  @impl true
  def handle_event("search", %{"query" => query}, socket),
    do: {:noreply, socket |> assign(query: to_string(query)) |> load()}

  def handle_event("validate_board", %{"board" => params}, socket),
    do: {:noreply, assign(socket, board_form: board_form(params))}

  def handle_event("create_board", %{"board" => params}, socket) do
    name = text(params["name"])
    admin = %{"name" => text(params["admin_name"]), "username" => text(params["username"])}

    with :ok <- check_admin(admin),
         {:ok, board} <- Boards.open(name),
         {:ok, {:ok, account, password}} <-
           Boards.run(board.code, fn -> {:ok, create_admin(admin)} end) do
      {:noreply,
       socket
       |> reveal(board, account, password)
       |> assign(board_form: board_form(%{}))
       |> put_flash(:info, gettext("Board %{name} opened.", name: board.name))
       |> load()}
    else
      {:error, :invalid_name} ->
        {:noreply,
         assign(socket,
           board_form:
             board_form(params,
               name: {gettext("Please enter a name (80 characters at most)."), []}
             )
         )}

      {:error, :invalid_admin} ->
        {:noreply,
         assign(socket,
           board_form: board_form(params, username: {OpenController.admin_error(), []})
         )}

      _ ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("The board could not be created. See the server's log.")
         )}
    end
  end

  def handle_event("show_access", %{"code" => code}, socket),
    do: {:noreply, socket |> assign(access_code: code) |> load()}

  def handle_event("cancel_access", _params, socket),
    do: {:noreply, socket |> assign(access_code: nil) |> load()}

  def handle_event("new_admin_password", %{"code" => code, "username" => username}, socket) do
    with %{active: true} = board <- Boards.get(code),
         {:ok, {:ok, account, password}} <-
           Boards.run(code, fn ->
             with {:ok, account, password} <- Accounts.recover_admin(username, @operator) do
               RequirePin.disconnect(code, account)
               {:ok, {:ok, account, password}}
             end
           end) do
      {:noreply, socket |> assign(access_code: nil) |> reveal(board, account, password) |> load()}
    else
      %{active: false} ->
        {:noreply, put_flash(socket, :error, gettext("Activate the board first."))}

      _ ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Not a valid username: 2 to 40 letters a–z, digits, dot, dash or underscore.")
         )}
    end
  end

  def handle_event("deactivate", %{"code" => code}, socket) do
    # Closes every page open on the board, then the board itself.
    Boards.run(code, fn ->
      Enum.each(Accounts.list_accounts(), &RequirePin.disconnect(code, &1))
      Enum.each(Accounts.list_device_links(), &RequirePin.disconnect(code, &1))
    end)

    RequirePin.disconnect_board(code)

    socket =
      case Boards.deactivate(code) do
        {:ok, board} ->
          put_flash(socket, :info, gettext("Board %{name} deactivated.", name: board.name))

        _ ->
          put_flash(socket, :error, gettext("The board could not be deactivated."))
      end

    {:noreply, load(socket)}
  end

  def handle_event("activate", %{"code" => code}, socket) do
    socket =
      case Boards.activate(code) do
        {:ok, board} ->
          put_flash(socket, :info, gettext("Board %{name} is open again.", name: board.name))

        _ ->
          put_flash(socket, :error, gettext("The board could not be activated."))
      end

    {:noreply, load(socket)}
  end

  def handle_event("ask_delete", %{"code" => code}, socket),
    do: {:noreply, socket |> assign(delete_code: code, delete_error: nil) |> load()}

  def handle_event("cancel_delete", _params, socket),
    do: {:noreply, socket |> assign(delete_code: nil, delete_error: nil) |> load()}

  def handle_event("delete_board", %{"code" => code, "confirm" => confirm}, socket) do
    socket =
      if String.replace(to_string(confirm), ~r/\D/, "") == code do
        case Boards.delete(code) do
          {:ok, board} ->
            socket
            |> assign(delete_code: nil, delete_error: nil)
            |> put_flash(:info, gettext("Board %{name} deleted.", name: board.name))

          {:error, :active} ->
            assign(socket, delete_error: gettext("Deactivate the board first."))

          {:error, reason} when is_binary(reason) ->
            assign(socket,
              delete_error:
                gettext(
                  "Nothing was deleted: its copies away from the server could not be deleted (%{reason}).",
                  reason: reason
                )
            )

          {:error, _} ->
            assign(socket, delete_code: nil)
        end
      else
        assign(socket, delete_error: gettext("Type the board's code to delete it."))
      end

    {:noreply, load(socket)}
  end

  def handle_event("hide_revealed", _params, socket),
    do: {:noreply, assign(socket, revealed: nil)}

  defp check_admin(admin) do
    # Before the board exists, so without looking for the same username in it.
    changeset = Account.changeset(%Account{}, Map.put(admin, "role", "admin"), unique: false)
    if changeset.valid?, do: :ok, else: {:error, :invalid_admin}
  end

  defp create_admin(admin),
    do: Accounts.create_account(Map.put(admin, "role", "admin"), @operator)

  defp reveal(socket, board, account, password) do
    assign(socket,
      revealed: %{
        board: board.name,
        code: board.code,
        username: account.username,
        password: password,
        link: url(~p"/login?#{[board: board.code]}")
      }
    )
  end

  defp text(value) when is_binary(value), do: String.trim(value)
  defp text(_), do: ""

  @doc false
  def size_text(bytes) when bytes < 1_000_000, do: "#{max(div(bytes, 1000), 1)} kB"
  def size_text(bytes), do: "#{Float.round(bytes / 1_000_000, 1)} MB"

  @doc false
  def changed_text(nil, _tz), do: gettext("never")

  def changed_text(unix, tz),
    do: unix |> DateTime.from_unix!() |> Labels.date_time(tz)
end
