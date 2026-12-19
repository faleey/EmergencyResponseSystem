defmodule EmergencyResponseWeb.JoinPushTest do
  use EmergencyResponseWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias EmergencyResponse.{Operations, Personnel, Push, Repo}
  alias EmergencyResponse.Push.Subscription

  setup %{conn: conn} do
    {:ok, station} = Operations.create_station(%{"name" => "Musterdorf"}, "t")
    {:ok, 1} = Personnel.import_members("Müller Änni", station.id, "t")
    [member] = Personnel.list_members()
    {:ok, _} = Personnel.check_in(member, station.id, "t")

    %{conn: init_test_session(conn, %{"locale" => "en"}), station: station, member: member}
  end

  defp enable_push(_ctx) do
    before = Application.get_env(:emergency_response, Push)
    Application.put_env(:emergency_response, Push, Keyword.put(before, :enabled, true))
    on_exit(fn -> Application.put_env(:emergency_response, Push, before) end)
  end

  defp open_page(ctx, phone) do
    conn =
      put_connect_params(ctx.conn, %{"member_token" => EmergencyResponseWeb.JoinLive.sign(phone)})

    {:ok, view, _html} = live(conn, ~p"/join/#{ctx.station.join_token}")
    view
  end

  defp waiting_phone(ctx) do
    {:ok, phone} = Personnel.register_phone(Personnel.get_member(ctx.member.id), ctx.station)
    phone
  end

  defp subscription do
    {public, _} = :crypto.generate_key(:ecdh, :prime256v1)

    %{
      "endpoint" => "https://updates.push.services.mozilla.com/wpush/v2/abc",
      "keys" => %{
        "p256dh" => Base.url_encode64(public, padding: false),
        "auth" => Base.url_encode64(:crypto.strong_rand_bytes(16), padding: false)
      }
    }
  end

  test "in the command post's own network the page does not offer notifications", ctx do
    {:ok, phone} = Personnel.approve_phone(waiting_phone(ctx).id, "EL")
    view = open_page(ctx, phone)

    assert has_element?(view, "#join-present")
    refute has_element?(view, "#join-push")
  end

  describe "on the internet" do
    setup :enable_push

    test "the page offers notifications with the server's key, to an approved phone", ctx do
      phone = waiting_phone(ctx)
      view = open_page(ctx, phone)

      # The hook shows nothing but the hint for iPhones until the phone is approved.
      assert has_element?(view, "#join-push[data-key='#{Push.public_key()}']")
      refute has_element?(view, "#join-push[data-approved]")

      {:ok, _} = Personnel.approve_phone(phone.id, "EL")
      assert has_element?(view, "#join-push[data-approved] #join-push-on")
    end

    test "an approved phone turns them on and off again", ctx do
      {:ok, phone} = Personnel.approve_phone(waiting_phone(ctx).id, "EL")
      view = open_page(ctx, phone)

      view
      |> element("#join-push")
      |> render_hook("push_subscribe", %{"subscription" => subscription()})

      assert_reply view, %{ok: true}

      path = "/join/#{ctx.station.join_token}"
      phone_id = phone.id

      assert [%Subscription{phone_id: ^phone_id, locale: "en", path: ^path}] =
               Repo.all(Subscription)

      view |> element("#join-push") |> render_hook("push_unsubscribe", %{})
      assert_reply view, %{ok: true}
      assert Repo.all(Subscription) == []
    end

    test "a subscription that is not one of a push service is refused", ctx do
      {:ok, phone} = Personnel.approve_phone(waiting_phone(ctx).id, "EL")
      view = open_page(ctx, phone)

      params = %{"subscription" => %{subscription() | "endpoint" => "https://example.com/x"}}
      view |> element("#join-push") |> render_hook("push_subscribe", params)

      assert_reply view, %{ok: false}
      assert Repo.all(Subscription) == []
    end

    test "a phone that is not approved cannot turn them on", ctx do
      view = open_page(ctx, waiting_phone(ctx))

      view
      |> element("#join-push")
      |> render_hook("push_subscribe", %{"subscription" => subscription()})

      assert Repo.all(Subscription) == []
    end
  end

  test "the page can be put on the home screen, the board cannot", ctx do
    page = ctx.conn |> get(~p"/join/#{ctx.station.join_token}") |> html_response(200)
    assert page =~ ~s(rel="manifest")

    board = ctx.conn |> get(~p"/") |> html_response(200)
    refute board =~ ~s(rel="manifest")
  end

  test "the service worker and the manifest are served from the top", ctx do
    assert ctx.conn |> get("/sw.js") |> response(200) =~ "showNotification"
    manifest = ctx.conn |> get("/manifest.webmanifest") |> response(200) |> Jason.decode!()
    assert manifest["display"] == "standalone"
  end
end
