defmodule EmergencyResponseWeb.LoginLimiter do
  @moduledoc """
  Stops guessing of the access PIN or a board's password: after a number of wrong attempts an address has
  to wait. Devices that are already logged in are not affected.

  All devices at the command post usually share one address, so the limit leaves
  room for a few people mistyping at the same time.
  """
  use GenServer
  use Gettext, backend: EmergencyResponseWeb.Gettext

  @max_attempts 10
  @window_seconds 600

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  Counts an attempt before the PIN is compared, so that parallel requests cannot
  exceed the limit. Returns `:ok` or `{:wait, seconds}`.
  """
  def attempt(ip, now \\ System.monotonic_time(:second)) do
    key = key(ip)

    with [{_, _, started}] when now - started >= @window_seconds <- :ets.lookup(__MODULE__, key),
         do: :ets.delete(__MODULE__, key)

    count = :ets.update_counter(__MODULE__, key, {2, 1}, {key, 0, now})

    if count <= @max_attempts do
      :ok
    else
      {:wait, remaining(key, now)}
    end
  end

  @doc "The PIN was right: forget the address's earlier mistakes."
  def reset(ip), do: :ets.delete(__MODULE__, key(ip))

  def max_attempts, do: @max_attempts

  @doc "What to tell somebody who has to wait."
  def message(seconds) do
    ngettext(
      "Too many wrong attempts. Try again in one minute.",
      "Too many wrong attempts. Try again in %{count} minutes.",
      ceil(seconds / 60)
    )
  end

  defp remaining(key, now) do
    case :ets.lookup(__MODULE__, key) do
      [{_, _, started}] -> max(started + @window_seconds - now, 1)
      [] -> 1
    end
  end

  # An IPv6 connection has a whole /64 network to itself.
  defp key({0, 0, 0, 0, 0, 0xFFFF, ab, cd}),
    do: {div(ab, 256), rem(ab, 256), div(cd, 256), rem(cd, 256)}

  defp key({a, b, c, d, _, _, _, _}), do: {a, b, c, d, :net}
  defp key(ipv4), do: ipv4

  @impl true
  def init(_opts) do
    :ets.new(__MODULE__, [:named_table, :public, :set, write_concurrency: true])
    schedule_cleanup()
    {:ok, nil}
  end

  @impl true
  def handle_info(:cleanup, state) do
    oldest = System.monotonic_time(:second) - @window_seconds
    :ets.select_delete(__MODULE__, [{{:_, :_, :"$1"}, [{:"=<", :"$1", oldest}], [true]}])
    schedule_cleanup()
    {:noreply, state}
  end

  defp schedule_cleanup, do: Process.send_after(self(), :cleanup, :timer.seconds(@window_seconds))
end
