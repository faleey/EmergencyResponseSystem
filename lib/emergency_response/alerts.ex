defmodule EmergencyResponse.Alerts do
  @moduledoc """
  Tells the operator about what nobody at a board would notice in time: a backup or the
  copy away from the server fails, the disk runs full, the data does not answer
  (`EmergencyResponse.Health`, checked every minute).

  Always logged. With `ALERT_WEBHOOK_URL` also posted there as JSON
  `{"text": "...", "status": "failed" | "resolved", ...}`, which Slack, Microsoft Teams
  (workflow webhook), Mattermost, Rocket.Chat and most monitoring services understand:
  once when a problem starts and once when it is over, not with every retry.
  """
  use GenServer

  require Logger

  alias EmergencyResponse.Health

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "Reports a problem. `key` names it, e.g. `{:backup, board}`; repeats are quiet."
  def failed(key, text), do: GenServer.cast(__MODULE__, {:failed, key, text})

  @doc "The problem named `key` is over (no-op if there was none)."
  def resolved(key), do: GenServer.cast(__MODULE__, {:resolved, key})

  @doc "Problems that are not over, `%{key => text}`."
  def active, do: GenServer.call(__MODULE__, :active)

  @doc false
  def check_now, do: GenServer.call(__MODULE__, :check)

  ## Server

  @impl true
  def init(nil) do
    schedule_check()
    {:ok, %{}}
  end

  @impl true
  def handle_cast({:failed, key, text}, active) do
    if Map.has_key?(active, key) do
      {:noreply, Map.put(active, key, text)}
    else
      Logger.error("Alert: #{text}")
      notify("failed", key, text)
      {:noreply, Map.put(active, key, text)}
    end
  end

  def handle_cast({:resolved, key}, active) do
    case Map.pop(active, key) do
      {nil, active} ->
        {:noreply, active}

      {text, active} ->
        Logger.info("Alert over: #{text}")
        notify("resolved", key, "Over: " <> text)
        {:noreply, active}
    end
  end

  @impl true
  def handle_call(:active, _from, active), do: {:reply, active, active}

  def handle_call(:check, _from, active), do: {:reply, :ok, check(active)}

  @impl true
  def handle_info(:check, active) do
    schedule_check()
    {:noreply, check(active)}
  end

  defp check(active) do
    problems = Map.new(Health.problems(), fn {key, text} -> {{:health, key}, text} end)

    active =
      Enum.reduce(problems, active, fn {key, text}, active ->
        {:noreply, active} = handle_cast({:failed, key, text}, active)
        active
      end)

    for {{:health, _} = key, _} <- active, not Map.has_key?(problems, key), reduce: active do
      active ->
        {:noreply, active} = handle_cast({:resolved, key}, active)
        active
    end
  end

  defp schedule_check do
    seconds = Application.get_env(:emergency_response, __MODULE__, [])[:check_seconds] || 60
    Process.send_after(self(), :check, :timer.seconds(seconds))
  end

  # Waits for the webhook, at most a few seconds: alerts are rare and in order.
  defp notify(status, key, text) do
    config = Application.get_env(:emergency_response, __MODULE__, [])

    if url = config[:webhook_url] do
      host = EmergencyResponseWeb.Endpoint.host()

      body = %{
        text: "Einsatzlage #{host}: #{text}",
        status: status,
        host: host,
        about: about(key)
      }

      options =
        Keyword.merge(
          [json: body, receive_timeout: 10_000, retry: :transient, max_retries: 1],
          config[:req_options] || []
        )

      case Req.post(url, options) do
        {:ok, %{status: code}} when code in 200..299 ->
          :ok

        {:ok, %{status: code}} ->
          Logger.warning("Alert webhook answered HTTP #{code}")

        {:error, error} ->
          Logger.warning("Alert webhook failed: #{Exception.message(error)}")
      end
    end
  end

  defp about({:health, what}), do: to_string(what)
  defp about({what, nil}), do: to_string(what)
  defp about({what, board}), do: "#{what} #{board}"
  defp about(other), do: inspect(other)
end
