defmodule EmergencyResponseWeb.JoinLiveTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.Operations

  setup %{conn: conn} do
    {:ok, north} = Operations.create_station(%{"name" => "Musterdorf"}, "t")
    {:ok, south} = Operations.create_station(%{"name" => "Beispielwil"}, "t")
    {:ok, 1} = Operations.import_members("Kpl Müller Änni", north.id, "t")
    [member] = Operations.list_members()

    %{
      conn: init_test_session(conn, %{"locale" => "de"}),
      north: north,
      south: south,
      member: member
    }
  end

  defp search(view, q), do: view |> form("#join-search-form", %{"q" => q}) |> render_change()

  test "choosing a name checks in at the scanned firehouse", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/join/#{ctx.south.join_token}")

    search(view, "müll")
    view |> element("#join-member-#{ctx.member.id}") |> render_click()

    assert has_element?(view, "#join-present")
    assert Operations.get_member(ctx.member.id).present_station_id == ctx.south.id
    assert_push_event(view, "store-member", %{token: token})

    # The same phone is recognised at the other firehouse.
    conn = put_connect_params(ctx.conn, %{"member_token" => token})
    {:ok, view, _} = live(conn, ~p"/join/#{ctx.north.join_token}")
    view |> element("#join-check-in") |> render_click()
    assert Operations.get_member(ctx.member.id).present_station_id == ctx.north.id

    {:ok, _} = Operations.approve_phone(hd(Operations.list_phones()).id, "EL")
    view |> element("#join-check-out") |> render_click()
    assert Operations.get_member(ctx.member.id).present_station_id == nil
  end

  test "names are not listed before two letters are typed", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/join/#{ctx.north.join_token}")
    refute has_element?(view, "#join-results")
    search(view, "m")
    refute has_element?(view, "#join-results")
  end

  test "somebody who is not on the list registers and is checked in", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/join/#{ctx.north.join_token}")
    search(view, "Neu Nina")
    view |> element("#join-new-person") |> render_click()

    view
    |> form("#join-register-form", member: %{name: "Neu Nina", rank: "Sdt"})
    |> render_submit()

    assert has_element?(view, "#join-present")
    nina = Enum.find(Operations.list_members(), &(&1.name == "Neu Nina"))
    assert {nina.present_station_id, nina.home_station_id} == {ctx.north.id, ctx.north.id}
  end

  test "registering an existing name creates no duplicate", ctx do
    {:ok, phone} = Operations.self_register(ctx.north, %{"name" => "änni  MÜLLER"})
    assert phone.member_id == ctx.member.id
    assert length(Operations.list_members()) == 1
  end

  test "registering needs a name", ctx do
    assert {:error, %Ecto.Changeset{}} = Operations.self_register(ctx.north, %{"name" => " "})
  end

  test "the link sets the language, which can be changed on the phone" do
    {:ok, station} = Operations.create_station(%{"name" => "Beispielwil"}, "t")
    path = "/join/#{station.join_token}"
    conn = build_conn() |> put_req_header("accept-language", "en-US")

    {:ok, view, _} = live(conn, path <> "?locale=de")
    assert has_element?(view, "#join-locale-de[aria-current]")

    {:ok, conn} = view |> element("#join-locale-en") |> render_click() |> follow_redirect(conn)
    {:ok, view, _} = live(conn)
    assert has_element?(view, "#join-locale-en[aria-current]")
  end

  test "the assigned crew appears live on the phone", ctx do
    {:ok, team} = Operations.create_team(%{"name" => "1 TLF", "station_id" => ctx.north.id}, "t")
    {:ok, view, _} = live(ctx.conn, ~p"/join/#{ctx.north.join_token}")
    search(view, "müller")
    view |> element("#join-member-#{ctx.member.id}") |> render_click()

    {:ok, _} = Operations.place_member(Operations.get_member(ctx.member.id), team.id, "EL")
    assert has_element?(view, "#join-crew", "1 TLF")
  end

  test "an old QR code stops working after renewal", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/join/#{ctx.north.join_token}")
    {:ok, _} = Operations.renew_join_token(ctx.north, "t")

    assert has_element?(view, "#join-invalid")
    {:ok, view, _} = live(ctx.conn, ~p"/join/#{ctx.north.join_token}")
    assert has_element?(view, "#join-invalid")
  end

  test "works without the PIN while the board stays locked", ctx do
    Application.put_env(:emergency_response, :access_pin, "1234")
    on_exit(fn -> Application.put_env(:emergency_response, :access_pin, "") end)

    assert {:ok, _view, _} = live(ctx.conn, ~p"/join/#{ctx.north.join_token}")
    assert {:error, {:redirect, %{to: "/login"}}} = live(ctx.conn, ~p"/people")

    assert {:error, {:redirect, %{to: "/login"}}} =
             live(ctx.conn, ~p"/presence/#{ctx.north.id}/qr")
  end

  test "the check-in page shows and renews the QR code", ctx do
    {:ok, view, _} = live(ctx.conn, ~p"/presence/#{ctx.north.id}")
    view |> element("#show-qr") |> render_click()
    assert has_element?(view, "#join-qr svg")
    assert has_element?(view, "#join-url", ctx.north.join_token)

    view |> element("#renew-qr") |> render_click()
    refute has_element?(view, "#join-url", ctx.north.join_token)
  end
end
