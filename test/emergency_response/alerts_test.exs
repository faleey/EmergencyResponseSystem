defmodule EmergencyResponse.AlertsTest do
  use ExUnit.Case, async: false

  alias EmergencyResponse.Alerts

  setup do
    before = Application.get_env(:emergency_response, Alerts)
    on_exit(fn -> Application.put_env(:emergency_response, Alerts, before) end)

    Application.put_env(
      :emergency_response,
      Alerts,
      Keyword.put(before, :webhook_url, "https://hooks.example.ch/alert")
    )

    test = self()

    Req.Test.stub(Alerts, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:posted, Jason.decode!(body)})
      Req.Test.json(conn, %{})
    end)

    alerts = Process.whereis(Alerts)
    Req.Test.allow(Alerts, self(), alerts)

    # The regular check asks the database.
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(EmergencyResponse.Repo)
    Ecto.Adapters.SQL.Sandbox.allow(EmergencyResponse.Repo, owner, alerts)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  defp sync, do: :sys.get_state(Alerts)

  test "posts a problem once, and once when it is over" do
    key = {:backup, "#{System.unique_integer([:positive])}"}

    Alerts.failed(key, "Board 1: backup failed: no space")
    Alerts.failed(key, "Board 1: backup failed: no space")
    sync()

    assert_received {:posted, %{"status" => "failed", "text" => text, "about" => "backup " <> _}}
    assert text =~ "backup failed: no space"
    refute_received {:posted, _}

    Alerts.resolved(key)
    Alerts.resolved(key)
    sync()

    assert_received {:posted, %{"status" => "resolved", "text" => text}}
    assert text =~ "Over: Board 1"
    refute_received {:posted, _}
  end

  test "a full disk is reported by the regular check, and when there is room again" do
    Application.put_env(:emergency_response, :min_free_disk_mb, 1_000_000_000_000)
    on_exit(fn -> Application.delete_env(:emergency_response, :min_free_disk_mb) end)

    Alerts.check_now()
    assert_received {:posted, %{"status" => "failed", "about" => "disk", "text" => text}}
    assert text =~ "MB free"

    Application.delete_env(:emergency_response, :min_free_disk_mb)
    Alerts.check_now()
    assert_received {:posted, %{"status" => "resolved", "about" => "disk"}}
    refute_received {:posted, _}
  end

  test "a webhook that does not answer is logged, the alert is kept" do
    Req.Test.stub(Alerts, &Plug.Conn.send_resp(&1, 500, ""))
    key = {:offsite, "#{System.unique_integer([:positive])}"}

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        Alerts.failed(key, "copy failed")
        sync()
      end)

    assert log =~ "HTTP 500"
    assert Map.has_key?(Alerts.active(), key)
    Alerts.resolved(key)
    sync()
  end
end
