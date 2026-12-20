defmodule EmergencyResponse.PushTest do
  use EmergencyResponse.DataCase, async: false

  alias EmergencyResponse.{Messaging, Operations, Personnel, Push}
  alias EmergencyResponse.Push.Subscription

  @curve :prime256v1

  setup do
    before = Application.get_env(:emergency_response, Push)
    Application.put_env(:emergency_response, Push, Keyword.put(before, :enabled, true))
    on_exit(fn -> Application.put_env(:emergency_response, Push, before) end)

    # The push service: tells the test what it was sent, and answers 201.
    test = self()

    Req.Test.stub(Push, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:pushed, conn, body})
      Plug.Conn.send_resp(conn, 201, "")
    end)

    {:ok, station} = Operations.create_station(%{"name" => "Musterdorf"}, "t")
    {:ok, 2} = Personnel.import_members("Müller Änni\nMeier Max", station.id, "t")
    [max, anni] = Personnel.list_members() |> Enum.sort_by(& &1.name)
    {:ok, team} = Operations.create_team(%{"name" => "TLF"}, "t")

    {:ok, incident} =
      Operations.create_incident(
        %{"type" => "water_building", "title" => "Keller", "address" => "Hauptstrasse 1"},
        [],
        "t"
      )

    %{station: station, anni: anni, max: max, team: team, incident: incident}
  end

  # A person who is checked in, on the unit, with an approved phone that has turned
  # notifications on. Returns what the phone needs to read them.
  defp phone(ctx, member, opts \\ []) do
    {:ok, _} = Personnel.check_in(member, ctx.station.id, "t")

    if Keyword.get(opts, :crew, true),
      do: {:ok, _} = Personnel.place_member(member, ctx.team.id, "t")

    {:ok, phone} = Personnel.register_phone(Personnel.get_member(member.id), ctx.station)
    {:ok, phone} = Personnel.approve_phone(phone.id, "t")

    {public, private} = :crypto.generate_key(:ecdh, @curve)
    auth = :crypto.strong_rand_bytes(16)
    host = Keyword.get(opts, :host, "fcm.googleapis.com")

    {:ok, _} =
      Push.subscribe(phone, subscription("https://#{host}/send/#{phone.id}", public, auth),
        locale: Keyword.get(opts, :locale, "de"),
        path: "/join/abc"
      )

    %{phone: phone, public: public, private: private, auth: auth}
  end

  defp subscription(endpoint, public, auth) do
    %{
      "endpoint" => endpoint,
      "keys" => %{
        "p256dh" => Base.url_encode64(public, padding: false),
        "auth" => Base.url_encode64(auth, padding: false)
      }
    }
  end

  # What the phone's browser does with a message (RFC 8291), to read what was sent.
  defp read(body, %{public: public, private: private, auth: auth}) do
    <<salt::binary-16, 4096::32, 65, server_public::binary-65, encrypted::binary>> = body
    size = byte_size(encrypted) - 16
    <<encrypted::binary-size(^size), tag::binary>> = encrypted

    shared = :crypto.compute_key(:ecdh, server_public, private, @curve)
    key = hkdf(auth, shared, "WebPush: info\0" <> public <> server_public, 32)
    content_key = hkdf(salt, key, "Content-Encoding: aes128gcm\0", 16)
    nonce = hkdf(salt, key, "Content-Encoding: nonce\0", 12)

    text =
      :crypto.crypto_one_time_aead(:aes_128_gcm, content_key, nonce, encrypted, "", tag, false)

    Jason.decode!(binary_part(text, 0, byte_size(text) - 1))
  end

  defp hkdf(salt, input, info, length) do
    key = :crypto.mac(:hmac, :sha256, salt, input)
    binary_part(:crypto.mac(:hmac, :sha256, key, info <> <<1>>), 0, length)
  end

  defp pushed_to(%{phone: phone}) do
    path = "/send/#{phone.id}"
    assert_received {:pushed, %Plug.Conn{request_path: ^path} = conn, body}
    {conn, body}
  end

  describe "a phone" do
    test "has one subscription, the newest", ctx do
      phone = phone(ctx, ctx.anni)
      {public, _} = :crypto.generate_key(:ecdh, @curve)
      new = subscription("https://web.push.apple.com/new", public, phone.auth)

      assert {:ok, _} = Push.subscribe(phone.phone, new, locale: "en", path: "/join/abc")

      assert [%Subscription{endpoint: "https://web.push.apple.com/new", locale: "en"}] =
               Repo.all(Subscription)
    end

    test "that is not approved cannot subscribe", ctx do
      {:ok, waiting} = Personnel.register_phone(ctx.anni, ctx.station)
      {public, _} = :crypto.generate_key(:ecdh, @curve)
      params = subscription("https://fcm.googleapis.com/x", public, :crypto.strong_rand_bytes(16))

      assert {:error, :not_approved} = Push.subscribe(waiting, params, locale: "de", path: "/")
    end

    test "can only name a browser's push service, with keys of the right kind", ctx do
      phone = phone(ctx, ctx.anni)
      {public, _} = :crypto.generate_key(:ecdh, @curve)
      auth = :crypto.strong_rand_bytes(16)
      opts = [locale: "de", path: "/join/abc"]

      for endpoint <- [
            "https://example.com/push",
            "http://fcm.googleapis.com/x",
            "https://fcm.googleapis.com:8443/x",
            "https://fcm.googleapis.com.example.com/x",
            "https://user@fcm.googleapis.com/x",
            "https://127.0.0.1/x",
            "nothing"
          ] do
        assert {:error, changeset} =
                 Push.subscribe(phone.phone, subscription(endpoint, public, auth), opts)

        assert %{endpoint: [_]} = errors_on(changeset)
      end

      assert {:error, changeset} =
               Push.subscribe(
                 phone.phone,
                 subscription("https://fcm.googleapis.com/x", "short", auth),
                 opts
               )

      assert %{p256dh: [_]} = errors_on(changeset)
      assert {:error, _} = Push.subscribe(phone.phone, %{"endpoint" => 1, "keys" => "x"}, opts)
    end

    test "loses its subscription when it turns notifications off or is disconnected", ctx do
      anni = phone(ctx, ctx.anni)
      max = phone(ctx, ctx.max)

      :ok = Push.unsubscribe(anni.phone)
      {:ok, _} = Personnel.remove_phone(max.phone.id, "t")
      assert Repo.all(Subscription) == []
    end
  end

  describe "a message from the command post" do
    test "to a unit reaches its crew, encrypted for each phone", ctx do
      anni = phone(ctx, ctx.anni)
      max = phone(ctx, ctx.max, locale: "en")

      {:ok, message} = Messaging.send_message(ctx.team, %{"text" => "Zurück ins Magazin"}, "EL")

      {conn, body} = pushed_to(anni)
      refute body =~ "Magazin"
      # (The test's push service is not shown "content-encoding": see web_push_test.)
      assert ["vapid t=" <> _] = Plug.Conn.get_req_header(conn, "authorization")

      assert read(body, anni) == %{
               "title" => "Kommandoposten",
               "body" => "Zurück ins Magazin",
               "tag" => "message-#{message.id}",
               "url" => "/join/abc"
             }

      # In the language of each phone.
      {_conn, body} = pushed_to(max)
      assert %{"title" => "Command post"} = read(body, max)
    end

    test "to one person reaches only that person", ctx do
      anni = phone(ctx, ctx.anni)
      _max = phone(ctx, ctx.max)

      {:ok, _} =
        Messaging.send_message(
          Personnel.get_member(ctx.anni.id),
          %{"text" => "Bitte melden"},
          "EL"
        )

      {_conn, body} = pushed_to(anni)
      assert %{"title" => "Nachricht für dich", "body" => "Bitte melden"} = read(body, anni)
      refute_received {:pushed, _, _}
    end

    test "to everybody reaches all who are checked in, also without a unit", ctx do
      anni = phone(ctx, ctx.anni)
      max = phone(ctx, ctx.max, crew: false)

      {:ok, _} = Messaging.send_message(nil, %{"text" => "Verpflegung um 12"}, "EL")

      {_conn, body} = pushed_to(anni)
      assert %{"title" => "Durchsage"} = read(body, anni)
      pushed_to(max)
    end

    test "does not reach somebody who has checked out", ctx do
      _anni = phone(ctx, ctx.anni)
      {:ok, _} = Personnel.check_out(Personnel.get_member(ctx.anni.id), "t")

      {:ok, _} = Messaging.send_message(nil, %{"text" => "Verpflegung um 12"}, "EL")
      refute_received {:pushed, _, _}
    end

    test "that is very long is shortened", ctx do
      anni = phone(ctx, ctx.anni)
      {:ok, _} = Messaging.send_message(ctx.team, %{"text" => String.duplicate("ä", 1000)}, "EL")

      {_conn, body} = pushed_to(anni)
      assert %{"body" => text} = read(body, anni)
      assert String.length(text) == 300
      assert String.ends_with?(text, "…")
    end
  end

  describe "a new job" do
    test "reaches the crew of the unit that was assigned", ctx do
      anni = phone(ctx, ctx.anni)
      _max = phone(ctx, ctx.max, crew: false)

      {:ok, _} = Operations.assign_team(ctx.team, ctx.incident.id, "EL")

      {conn, body} = pushed_to(anni)
      assert Plug.Conn.get_req_header(conn, "topic") == ["job"]

      assert read(body, anni) == %{
               "title" => "Neuer Auftrag #1: Keller",
               "body" => "Hauptstrasse 1",
               "tag" => "job",
               "url" => "/join/abc"
             }

      refute_received {:pushed, _, _}
    end

    test "is also told when the unit is chosen in the incident", ctx do
      anni = phone(ctx, ctx.anni)

      {:ok, _} =
        Operations.create_incident(%{"type" => "tree", "title" => "Baum"}, [ctx.team.id], "EL")

      {_conn, body} = pushed_to(anni)
      assert %{"title" => "Neuer Auftrag #2: Baum"} = read(body, anni)
    end

    test "is not told when the unit is released or only changes its status", ctx do
      _anni = phone(ctx, ctx.anni)
      {:ok, team} = Operations.assign_team(ctx.team, ctx.incident.id, "EL")
      assert_received {:pushed, _, _}

      {:ok, team} = Operations.set_team_status(team, "on_site", "EL")
      {:ok, _} = Operations.assign_team(team, nil, "EL")
      refute_received {:pushed, _, _}
    end

    test "that was not saved is told to nobody, also not with the next change", ctx do
      _anni = phone(ctx, ctx.anni)
      {:ok, _} = Operations.set_incident_status(ctx.incident, "done", "EL")

      assert {:error, :incident_closed} = Operations.assign_team(ctx.team, ctx.incident.id, "EL")
      {:ok, _} = Operations.add_note(%{"note" => "x"}, "EL")
      refute_received {:pushed, _, _}
    end
  end

  describe "the push service" do
    test "that no longer knows a phone makes the board forget its subscription", ctx do
      _anni = phone(ctx, ctx.anni)
      Req.Test.stub(Push, &Plug.Conn.send_resp(&1, 410, ""))

      {:ok, _} = Messaging.send_message(ctx.team, %{"text" => "x"}, "EL")
      assert Repo.all(Subscription) == []
    end

    test "that fails does not stop the message, and the subscription stays", ctx do
      _anni = phone(ctx, ctx.anni)
      Req.Test.stub(Push, &Plug.Conn.send_resp(&1, 500, ""))

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:ok, _} = Messaging.send_message(ctx.team, %{"text" => "x"}, "EL")
        end)

      assert log =~ "Notification refused by fcm.googleapis.com: HTTP 500"
      assert [_] = Repo.all(Subscription)
    end
  end

  test "nothing is sent where notifications are off, as in the command post's network", ctx do
    _anni = phone(ctx, ctx.anni)
    config = Application.get_env(:emergency_response, Push)
    Application.put_env(:emergency_response, Push, Keyword.put(config, :enabled, false))

    {:ok, _} = Messaging.send_message(ctx.team, %{"text" => "x"}, "EL")
    refute_received {:pushed, _, _}
  end
end
