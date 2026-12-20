defmodule EmergencyResponseWeb.AccessibilityServerTest do
  @moduledoc "The pages that only a server on the internet has. The others: AccessibilityTest."
  use ExUnit.Case, async: false

  use EmergencyResponseWeb, :verified_routes
  import EmergencyResponse.Accessibility
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn

  alias EmergencyResponse.{Accounts, Boards}

  @endpoint EmergencyResponseWeb.Endpoint
  @password "sicheres passwort"
  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    put_env(:boards_dir, dir)
    put_env(:opening_code, "code")
    put_env(:operator_password, @password)
    start_supervised!(Boards)
    on_exit(&Boards.leave/0)
    {:ok, board} = Boards.open("Feuerwehr Musterdorf")

    {:ok, _} =
      Boards.run(board.code, fn ->
        {:ok, _} =
          Accounts.create_first_admin(%{"name" => "Admin", "username" => "admin"}, @password)
      end)

    %{board: board}
  end

  defp put_env(key, value) do
    before = Application.get_env(:emergency_response, key)
    Application.put_env(:emergency_response, key, value)
    on_exit(fn -> Application.put_env(:emergency_response, key, before) end)
  end

  defp new_conn do
    n = System.unique_integer([:positive])

    build_conn()
    |> put_req_header("x-forwarded-for", "10.1.#{rem(div(n, 256), 256)}.#{rem(n, 256)}")
    |> put_req_header("x-forwarded-proto", "https")
  end

  defp check(conn, path), do: conn |> get(path) |> html_response(200) |> assert_accessible(path)

  test "login and opening a board" do
    for path <- [~p"/login", ~p"/open", ~p"/operator/login"], do: check(new_conn(), path)
  end

  test "the pages of a board's admin", %{board: board} do
    login = %{"board" => board.code, "username" => "admin", "password" => @password}
    conn = new_conn() |> post(~p"/login", login) |> recycle()

    for path <- [~p"/", ~p"/settings", ~p"/access", ~p"/account", ~p"/accounts"],
        do: check(conn, path)

    {:ok, view, _} = live(conn, ~p"/accounts")
    view |> render() |> assert_accessible("logins")
  end

  test "the operator's overview" do
    conn = new_conn() |> post(~p"/operator/login", %{"password" => @password}) |> recycle()
    {:ok, view, _} = live(conn, ~p"/operator")
    view |> render() |> assert_accessible("operator")
  end
end
