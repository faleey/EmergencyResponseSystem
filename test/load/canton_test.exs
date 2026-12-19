defmodule EmergencyResponse.Load.CantonTest do
  @moduledoc """
  A storm over a whole canton on one server: many boards open, some of them busy at the
  same time with their boards, big screens, printouts and crews' phones open, all of
  them changing things at once; then every board's backup at the same moment.

  Not part of `mix test`. Run it with

      mix test --only load

  and change its size with `LOAD_BOARDS` (boards on the server, default 80),
  `LOAD_ACTIVE` (busy at the same time, 20), `LOAD_PHONES` (crews' phones per busy
  board, 10) and `LOAD_CHANGES` (changes per busy board, 30). It prints what it
  measured and fails if a page misses a change or a change takes longer than
  `LOAD_MAX_P95_MS` (95th percentile, default 1000 ms).

  The pages run in the same VM through `Phoenix.LiveViewTest`, without browsers and
  sockets: it measures the server's work per change, not the network.
  """
  use ExUnit.Case, async: false

  use EmergencyResponseWeb, :verified_routes
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn

  alias EmergencyResponse.{Boards, Operations, Personnel}
  alias EmergencyResponse.Operations.Snapshot

  @endpoint EmergencyResponseWeb.Endpoint
  @moduletag :load
  @moduletag :tmp_dir
  @moduletag timeout: :infinity

  defp setting(name, default),
    do: name |> System.get_env(to_string(default)) |> String.to_integer()

  setup %{tmp_dir: dir} do
    put_env(:boards_dir, dir)
    put_env(:cache_incident_types, true)
    put_env(EmergencyResponse.Backup, dir: nil, interval_minutes: 60 * 24)
    start_supervised!(Boards)
    on_exit(&Boards.leave/0)
    :ok
  end

  defp put_env(key, value) do
    before = Application.get_env(:emergency_response, key)
    Application.put_env(:emergency_response, key, value)
    on_exit(fn -> Application.put_env(:emergency_response, key, before) end)
  end

  test "a storm over the canton" do
    boards = setting("LOAD_BOARDS", 80)
    active = min(setting("LOAD_ACTIVE", 20), boards)
    phones = setting("LOAD_PHONES", 10)
    changes = setting("LOAD_CHANGES", 30)
    max_p95 = setting("LOAD_MAX_P95_MS", 1000)

    report("Server", "#{boards} boards, #{active} busy, #{phones} phones and 5 pages each")

    {opened, all} = timed(fn -> for n <- 1..boards, do: open_board(n) end)
    report("Opening the boards", "#{ms(opened)} ms, #{memory()}")

    busy = Enum.take(all, active)

    # LiveViewTest opens pages only from the test process.
    {connected, pages} =
      timed(fn -> busy |> Enum.map(&open_pages(&1, phones)) |> Map.new() end)

    page_count = pages |> Map.values() |> Enum.map(&length(&1.views)) |> Enum.sum()
    report("Pages connected", "#{page_count} in #{ms(connected)} ms, #{memory()}")

    queries = count_queries()
    work_before = work_by_part()

    {stormed, durations} =
      timed(fn ->
        busy
        |> parallel(fn {board, seed} -> storm(board, seed, changes) end)
        |> List.flatten()
      end)

    {caught_up, _} =
      timed(fn ->
        pages
        |> Map.values()
        |> Enum.flat_map(& &1.views)
        |> Enum.each(&render/1)
      end)

    total = active * changes
    sorted = Enum.sort(durations)
    p50 = percentile(sorted, 50)
    p95 = percentile(sorted, 95)

    report(
      "Changes",
      "#{total} in #{ms(stormed)} ms (#{round(total / max(stormed, 1) * 1_000_000)}/s)"
    )

    report(
      "One change",
      "median #{ms(p50)} ms, 95% #{ms(p95)} ms, max #{ms(List.last(sorted))} ms"
    )

    report("Pages up to date", "#{ms(caught_up)} ms after the last change")
    report("Database queries", "#{div(queries.(), total)} per change, all pages included")

    work =
      Map.merge(work_by_part(), work_before, fn _, after_storm, before -> after_storm - before end)

    sum = work |> Map.values() |> Enum.sum()

    report(
      "Work during the changes",
      work
      |> Enum.sort_by(fn {_, n} -> -n end)
      |> Enum.map_join(", ", fn {part, n} -> "#{part} #{round(n * 100 / max(sum, 1))}%" end)
    )

    report("Memory", memory())

    [{first, _} | _] = busy

    {loading, _} =
      timed(fn -> on(first, fn -> for _ <- 1..20, do: Snapshot.load() end) end)

    report("Loading a busy board once", "#{Float.round(loading / 20_000, 1)} ms")

    {backed_up, _} = timed(fn -> backup_all(all) end)
    report("Backup of every board at once", "#{ms(backed_up)} ms")

    for {board, _seed} <- busy do
      %{views: [view | _]} = pages[board.code]
      last = "Sturm #{board.code} #{changes}"
      assert render(view) =~ last, "#{board.code} misses its last change"
    end

    assert ms(p95) <= max_p95, "95% of the changes took up to #{ms(p95)} ms"
  end

  # A board with what a fire brigade has: stations, teams, people, some incidents.
  defp open_board(n) do
    {:ok, board} = Boards.open("Feuerwehr #{n}")

    seed =
      on(board, fn ->
        {:ok, station} = Operations.create_station(%{"name" => "Magazin #{n}"}, "t")

        teams =
          for t <- 1..10 do
            {:ok, team} =
              Operations.create_team(%{"name" => "Gruppe #{t}", "station_id" => station.id}, "t")

            team
          end

        members =
          for m <- 1..60 do
            {:ok, member} = Personnel.create_member(%{"name" => "Muster #{m}"}, "t")
            member
          end

        for t <- 1..5,
            do: {:ok, _} = Operations.create_incident(%{"title" => "Keller #{t}"}, [], "t")

        # A night's journal: the board shows the newest 200.
        for t <- 1..150, do: {:ok, _} = Operations.add_note(%{"note" => "Meldung #{t}"}, "t")

        %{station: station, teams: teams, members: members}
      end)

    {board, seed}
  end

  # 3 boards, a big screen, a printout and the crews' phones of a busy board.
  defp open_pages({board, seed}, phones) do
    conn = logged_in(board)

    tokens =
      on(board, fn ->
        crew = Enum.take(seed.members, phones)

        crew
        |> Enum.chunk_every(2)
        |> Enum.zip(seed.teams)
        |> Enum.each(fn {members, team} ->
          {:ok, _} = Personnel.set_crew(team, Enum.map(members, & &1.id), "t")
        end)

        Enum.map(crew, &EmergencyResponseWeb.ConnCase.approved_phone_token/1)
      end)

    views =
      for path <- [~p"/", ~p"/", ~p"/", ~p"/screen", ~p"/print"] do
        {:ok, view, _} = live(conn, path)
        view
      end

    phone_views =
      for token <- tokens do
        {:ok, view, _} =
          new_conn()
          |> put_connect_params(%{"member_token" => token})
          |> live(~p"/join/#{board.code <> "-" <> seed.station.join_token}")

        view
      end

    {board.code, %{views: views ++ phone_views}}
  end

  # Incidents, teams sent out and back, notes: what a command post does in a storm.
  defp storm(board, seed, changes) do
    :ok = Boards.enter(board.code)

    for n <- 1..changes do
      # Pacing like people at a keyboard, not a way to wait for something.
      Process.sleep(:rand.uniform(100))
      # Sent out at 3k+1, back at 3k+2.
      team = Enum.at(seed.teams, rem(div(n, 3), length(seed.teams)))

      {time, _} =
        :timer.tc(fn ->
          case rem(n, 3) do
            0 ->
              {:ok, _} = Operations.add_note(%{"note" => "Lage #{n}"}, "EL")

            1 ->
              {:ok, incident} =
                Operations.create_incident(%{"title" => "Wasser #{n}"}, [team.id], "EL")

              incident

            2 ->
              {:ok, _} = Operations.assign_team(Operations.get_team(team.id), nil, "EL")
          end
        end)

      time
    end
    |> tap(fn _ ->
      # Last, so the pages can be checked for it.
      {:ok, _} =
        Operations.create_incident(%{"title" => "Sturm #{board.code} #{changes}"}, [], "EL")

      Boards.leave()
    end)
  end

  defp backup_all(all) do
    for {board, _} <- all do
      [{pid, _}] =
        Registry.lookup(Boards.Registry, board.code)
        |> then(fn [{sup, _}] -> Supervisor.which_children(sup) end)
        |> Enum.filter(fn {id, _, _, _} -> id == EmergencyResponse.Backup end)
        |> Enum.map(fn {_, pid, _, _} -> {pid, nil} end)

      send(pid, :backup)
      pid
    end
    |> Enum.each(&:sys.get_state/1)
  end

  ## Helpers

  defp on(board, fun) do
    :ok = Boards.enter(board.code)
    result = fun.()
    Boards.leave()
    result
  end

  defp parallel(items, fun) do
    items
    |> Task.async_stream(fun, max_concurrency: length(items) + 1, timeout: :infinity)
    |> Enum.map(fn {:ok, result} -> result end)
  end

  defp new_conn do
    n = System.unique_integer([:positive])
    ip = "10.#{rem(div(n, 65_536), 256)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}"

    build_conn()
    |> put_req_header("x-forwarded-for", ip)
    |> put_req_header("x-forwarded-proto", "https")
  end

  defp logged_in(board),
    do: post(new_conn(), ~p"/login", %{"board" => board.code, "password" => board.password})

  defp count_queries do
    counter = :counters.new(1, [:write_concurrency])
    id = {__MODULE__, make_ref()}

    :telemetry.attach(
      id,
      [:emergency_response, :repo, :query],
      fn _, _, _, _ -> :counters.add(counter, 1, 1) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
    fn -> :counters.get(counter, 1) end
  end

  # Reductions (the VM's unit of work) by kind of process. The test's clients stand in
  # for the browsers: their work is not the server's.
  defp work_by_part do
    for pid <- Process.list(),
        info = Process.info(pid, [:reductions, :dictionary, :initial_call]),
        info != nil,
        reduce: %{} do
      acc -> Map.update(acc, part(info), info[:reductions], &(&1 + info[:reductions]))
    end
  end

  defp part(info) do
    case {info[:dictionary][:"$initial_call"], info[:initial_call]} do
      {{Phoenix.LiveViewTest.ClientProxy, _, _}, _} -> "test clients (browsers)"
      {{module, :mount, _}, _} -> module |> Module.split() |> List.last()
      {{Task.Supervised, _, _}, _} -> "changes (writers)"
      {{EmergencyResponse.Backup, _, _}, _} -> "backups"
      {{DBConnection.Connection, _, _}, _} -> "database"
      _ -> "other"
    end
  end

  defp timed(fun), do: :timer.tc(fun)
  defp ms(microseconds), do: div(microseconds, 1000)

  defp percentile(sorted, p),
    do: Enum.at(sorted, min(length(sorted) - 1, div(length(sorted) * p, 100)))

  defp memory do
    mb = div(:erlang.memory(:total), 1024 * 1024)
    "#{mb} MB, #{:erlang.system_info(:process_count)} processes"
  end

  defp report(what, result),
    do: IO.puts(String.pad_trailing(what, 32) <> result)
end
