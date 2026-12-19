defmodule EmergencyResponseWeb.OperatorTest do
  @moduledoc "The server operator's overview of all boards (`OperatorLive`)."
  use ExUnit.Case, async: false

  use EmergencyResponseWeb, :verified_routes
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn

  alias EmergencyResponse.{Accounts, Boards}

  @endpoint EmergencyResponseWeb.Endpoint
  @operator_password "betreiber passwort"
  @password "sicheres passwort"
  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    put_env(:boards_dir, dir)
    put_env(:opening_code, "")
    put_env(:operator_password, @operator_password)
    start_supervised!(Boards)
    on_exit(&Boards.leave/0)

    {:ok, north} = Boards.open("Feuerwehr Nord")

    {:ok, _} =
      Boards.run(north.code, fn ->
        Accounts.create_first_admin(%{"name" => "Admin", "username" => "admin"}, @password)
      end)

    %{north: north}
  end

  defp put_env(key, value) do
    before = Application.get_env(:emergency_response, key)
    Application.put_env(:emergency_response, key, value)
    on_exit(fn -> Application.put_env(:emergency_response, key, before) end)
  end

  defp new_conn do
    n = System.unique_integer([:positive])
    ip = "10.#{rem(div(n, 65_536), 256)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}"

    build_conn()
    |> put_req_header("x-forwarded-for", ip)
    |> put_req_header("x-forwarded-proto", "https")
  end

  defp login(conn, code, username, password),
    do: post(conn, ~p"/login", %{"board" => code, "username" => username, "password" => password})

  defp operator do
    conn = post(new_conn(), ~p"/operator/login", %{"password" => @operator_password})
    assert redirected_to(conn) == "/operator"
    recycle(conn)
  end

  defp text(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.text()
    |> String.trim()
  end

  describe "login" do
    test "needs the operator password" do
      assert redirected_to(get(new_conn(), ~p"/operator")) == "/operator/login"

      conn = post(new_conn(), ~p"/operator/login", %{"password" => "falsch"})
      assert html_response(conn, 200) =~ "operator-error"

      assert {:ok, _, _} = live(operator(), ~p"/operator")
    end

    test "a board's admin is not the operator", %{north: north} do
      conn = login(new_conn(), north.code, "admin", @password)
      assert redirected_to(get(recycle(conn), ~p"/operator")) == "/operator/login"
    end

    test "a new operator password logs the operator out" do
      conn = operator()
      put_env(:operator_password, "ein ganz anderes passwort")
      assert {:error, {:redirect, %{to: "/operator/login"}}} = live(conn, ~p"/operator")
    end

    test "the pages are not there without an operator password" do
      put_env(:operator_password, "")
      assert response(get(new_conn(), ~p"/operator"), 404)
      assert response(get(new_conn(), ~p"/operator/login"), 404)
    end

    test "logging out" do
      conn = delete(operator(), ~p"/operator/logout")
      assert redirected_to(get(recycle(conn), ~p"/operator")) == "/operator/login"
    end
  end

  describe "boards" do
    test "are listed with their state", %{north: north} do
      {:ok, view, _} = live(operator(), ~p"/operator")
      assert has_element?(view, "#boards-#{north.code}", "Feuerwehr Nord")
      assert has_element?(view, "#operator-stats", "1")

      view |> form("#board-search", query: "süd") |> render_change()
      refute has_element?(view, "#boards-#{north.code}")
      view |> form("#board-search", query: north.code) |> render_change()
      assert has_element?(view, "#boards-#{north.code}")
    end

    test "are opened with their first admin" do
      {:ok, view, _} = live(operator(), ~p"/operator")

      view
      |> form("#board-form",
        board: %{name: "Feuerwehr West", admin_name: "Anna Muster", username: "anna"}
      )
      |> render_submit()

      code = text(view, "#revealed-code")
      password = text(view, "#revealed-value")
      assert text(view, "#revealed-username") == "anna"
      assert has_element?(view, "#boards-#{code}", "Feuerwehr West")

      conn = login(new_conn(), code, "anna", password)
      assert redirected_to(conn) == "/"
      assert {:ok, _, _} = live(recycle(conn), ~p"/accounts")
    end

    test "are not opened with an invalid name or admin" do
      {:ok, view, _} = live(operator(), ~p"/operator")
      before = length(Boards.list())

      for params <- [
            %{name: " ", admin_name: "Anna", username: "anna"},
            %{name: "Feuerwehr West", admin_name: "Anna", username: "Anna Muster"},
            %{name: "Feuerwehr West", admin_name: "", username: "anna"}
          ] do
        view |> form("#board-form", board: params) |> render_submit()
        refute has_element?(view, "#revealed")
      end

      assert length(Boards.list()) == before
    end

    test "get a new admin password", %{north: north} do
      {:ok, view, _} = live(operator(), ~p"/operator")
      id = Boards.run(north.code, fn -> hd(Accounts.list_accounts()).id end)
      EmergencyResponseWeb.Endpoint.subscribe("account:#{north.code}:#{id}")

      view |> element("#access-#{north.code}") |> render_click()
      view |> form("#access-form-#{north.code}", username: "admin") |> render_submit()

      password = text(view, "#revealed-value")
      assert_receive %Phoenix.Socket.Broadcast{event: "disconnect"}
      assert html_response(login(new_conn(), north.code, "admin", @password), 200)
      assert redirected_to(login(new_conn(), north.code, "admin", password)) == "/"
    end

    test "are deactivated and activated again", %{north: north} do
      board = recycle(login(new_conn(), north.code, "admin", @password))
      {:ok, _, _} = live(board, ~p"/")
      id = Boards.run(north.code, fn -> hd(Accounts.list_accounts()).id end)
      EmergencyResponseWeb.Endpoint.subscribe("account:#{north.code}:#{id}")

      {:ok, view, _} = live(operator(), ~p"/operator")
      view |> element("#deactivate-#{north.code}") |> render_click()

      assert_receive %Phoenix.Socket.Broadcast{event: "disconnect"}
      assert has_element?(view, "#deactivated-#{north.code}")
      refute Boards.get(north.code).active
      assert Boards.enter(north.code) == {:error, :deactivated}
      assert {:error, {:redirect, %{to: "/login"}}} = live(board, ~p"/")

      assert html_response(login(new_conn(), north.code, "admin", @password), 200) =~
               "deaktiviert"

      # Its last state is kept for good.
      assert [_] =
               north.code |> Boards.path() |> Path.join("backups/archive-*.db") |> Path.wildcard()

      view |> element("#activate-#{north.code}") |> render_click()
      refute has_element?(view, "#deactivated-#{north.code}")
      assert redirected_to(login(new_conn(), north.code, "admin", @password)) == "/"
    end
  end

  describe "deleting a board" do
    test "needs it deactivated and its code typed", %{north: north} do
      {:ok, view, _} = live(operator(), ~p"/operator")
      refute has_element?(view, "#delete-#{north.code}")

      view |> element("#deactivate-#{north.code}") |> render_click()
      view |> element("#delete-#{north.code}") |> render_click()
      view |> form("#delete-form-#{north.code}", confirm: "123456") |> render_submit()
      assert has_element?(view, "#delete-error")
      assert Boards.get(north.code)

      view |> form("#delete-form-#{north.code}", confirm: north.code) |> render_submit()
      refute has_element?(view, "#boards-#{north.code}")
      assert Boards.get(north.code) == nil
      refute File.exists?(Boards.path(north.code))
    end
  end

  describe "without an OPENING_CODE" do
    test "only the operator opens boards" do
      conn = get(new_conn(), ~p"/open")
      assert redirected_to(conn) == "/login"
      assert redirected_to(post(new_conn(), ~p"/open", %{"name" => "X"})) == "/login"
      refute html_response(get(new_conn(), ~p"/login"), 200) =~ "open-board-link"
    end
  end
end
