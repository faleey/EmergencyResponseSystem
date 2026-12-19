defmodule EmergencyResponse.Personnel do
  @moduledoc """
  The people (AdF): the personnel list, who is present at which firehouse, the crews of
  the teams and the personal phones.

  Writes follow the same pattern as in `EmergencyResponse.Operations`.
  """
  import Ecto.Query, warn: false

  import EmergencyResponse.Operations.Changes,
    only: [broadcast: 2, journal: 3, journal: 4, unless_gone: 1]

  alias EmergencyResponse.{Operations, Repo}
  alias EmergencyResponse.Operations.{Member, Phone, Station, Team}

  @max_pending_phones 100

  ## Personnel (AdF) and presence

  @doc "All members (active first), with their station and team preloaded."
  def list_members do
    Member
    |> order_by([m], desc: m.active, asc: m.name)
    |> preload([:team, :present_station, :home_station])
    |> Repo.all()
  end

  # One query with joins instead of one per association: every open phone loads its
  # person after every change.
  def get_member(id) when is_integer(id) do
    Repo.one(
      from m in Member,
        where: m.id == ^id,
        left_join: s in assoc(m, :present_station),
        left_join: t in assoc(m, :team),
        left_join: i in assoc(t, :incident),
        left_join: l in assoc(t, :leader),
        preload: [present_station: s, team: {t, incident: i, leader: l}]
    )
  end

  def get_member(_), do: nil

  @doc "Members who are checked in, whose phones messages can reach."
  def present_members, do: Enum.filter(list_members(), &(&1.present_station_id != nil))

  def change_member(%Member{} = member, attrs \\ %{}), do: Member.changeset(member, attrs)

  def create_member(attrs, actor) do
    %Member{} |> Member.changeset(attrs) |> Repo.insert() |> broadcast(actor)
  end

  def update_member(%Member{} = member, attrs, actor) do
    changeset = Member.changeset(member, attrs)
    unless_gone(fn -> Repo.update(changeset) end) |> broadcast(actor)
  end

  def delete_member(%Member{} = member, actor) do
    unless_gone(fn -> Repo.delete(member) end) |> broadcast(actor)
  end

  @ranks ~w(Sdt Gfr Kpl Four Wm Fw Adj Lt Oblt Hptm Maj Of)

  @doc """
  Adds many members at once, one per line. A line is either
  `Rank Name` (the rank is recognised if it is a known Swiss fire service
  rank, e.g. "Kpl Muster Hans") or tab/semicolon separated
  `Name; Rank; Function; Phone` (e.g. pasted from Excel).
  Returns `{:ok, count}`.
  """
  def import_members(text, home_station_id, actor) when is_binary(text) do
    rows =
      text
      |> String.split(["\r\n", "\n"])
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.map(&parse_member_line/1)
      |> Enum.map(&Map.put(&1, "home_station_id", home_station_id))

    Repo.transact(fn ->
      count =
        Enum.count(rows, fn attrs ->
          match?({:ok, _}, %Member{} |> Member.changeset(attrs) |> Repo.insert())
        end)

      {:ok, count}
    end)
    |> broadcast(actor)
  end

  defp parse_member_line(line) do
    if String.contains?(line, [";", "\t"]) do
      [name | rest] = line |> String.split([";", "\t"]) |> Enum.map(&String.trim/1)
      [rank, function, phone] = (rest ++ ["", "", ""]) |> Enum.take(3)
      %{"name" => name, "rank" => rank, "function" => function, "phone" => phone}
    else
      case String.split(line, " ", parts: 2) do
        [rank, name] ->
          if known_rank(rank),
            do: %{"rank" => known_rank(rank), "name" => name},
            else: %{"name" => line}

        _ ->
          %{"name" => line}
      end
    end
  end

  defp known_rank(word) do
    word = String.trim_trailing(word, ".")
    Enum.find(@ranks, &(String.downcase(&1) == String.downcase(word)))
  end

  @doc "Checks a member in at a station (moving them if present elsewhere)."
  def check_in(%Member{} = member, station_id, actor) do
    Repo.transact(fn -> {:ok, do_check_in(member, station_id, actor)} end) |> broadcast(actor)
  end

  @doc """
  Self check-in of somebody who did not find their name: adds them to the
  personnel list and registers their phone (see `register_phone/2`). If the name
  is already on the list, that person is used, so no duplicates appear.
  """
  def self_register(%Station{} = station, attrs) do
    attrs = Map.take(attrs, ["name", "rank"])
    changeset = Member.changeset(%Member{home_station_id: station.id}, attrs)
    name = Ecto.Changeset.get_field(changeset, :name)

    Repo.transact(fn ->
      case find_member_by_name(name) do
        %Member{} = member ->
          with :ok <- room_for_phone(), do: {:ok, do_register_phone(member, station)}

        nil ->
          with :ok <- room_for_phone(), {:ok, member} <- Repo.insert(changeset) do
            journal(
              "member_self_registered",
              %{"name" => Member.display_name(member)},
              self_actor(member)
            )

            {:ok, do_register_phone(member, station)}
          end
      end
    end)
    |> broadcast(name)
  end

  ## Personal phones

  @doc """
  A phone was used to choose this member's name. It has to be approved before it
  can do anything for them. The member is checked in right away, unless another
  phone is already connected to the name. Only a limited number of phones can wait
  for approval: `{:error, :too_many_phones}`.
  """
  def register_phone(%Member{} = member, %Station{} = station) do
    Repo.transact(fn ->
      with :ok <- room_for_phone(), do: {:ok, do_register_phone(member, station)}
    end)
    |> broadcast(self_actor(member))
  end

  # Somebody with a photo of the QR code could otherwise fill the board.
  defp room_for_phone do
    if count_pending_phones() < @max_pending_phones, do: :ok, else: {:error, :too_many_phones}
  end

  defp do_register_phone(member, station) do
    phone = Repo.insert!(%Phone{member_id: member.id, code: Phone.generate_code()})

    if phone_state(phone) == :pending,
      do: do_check_in(member, station.id, self_actor(member))

    phone
  end

  def get_phone(id) when is_integer(id), do: Repo.get(Phone, id)
  def get_phone(_), do: nil

  @doc "All phones with their member, longest waiting first."
  def list_phones, do: Phone |> order_by([p], asc: p.id) |> preload(:member) |> Repo.all()

  def count_pending_phones,
    do: Repo.one(from p in Phone, where: is_nil(p.approved_at), select: count(p.id))

  @doc """
  `:approved`, `:pending`, or `:taken` while another phone is connected to the
  same name.
  """
  def phone_state(%Phone{approved_at: nil, member_id: member_id}) do
    taken? =
      Repo.exists?(
        from p in Phone, where: p.member_id == ^member_id and not is_nil(p.approved_at)
      )

    if taken?, do: :taken, else: :pending
  end

  def phone_state(%Phone{}), do: :approved

  @doc "Connects the phone to its member, instead of any other phone."
  def approve_phone(id, actor) do
    Repo.transact(fn ->
      case get_phone(id) do
        nil ->
          {:error, :not_found}

        %Phone{approved_at: nil} = phone ->
          Repo.delete_all(
            from p in Phone, where: p.member_id == ^phone.member_id and p.id != ^phone.id
          )

          phone = Repo.preload(phone, :member)
          journal("phone_approved", %{"name" => Member.display_name(phone.member)}, actor)
          phone |> Ecto.Changeset.change(approved_at: DateTime.utc_now(:second)) |> Repo.update()

        phone ->
          {:ok, phone}
      end
    end)
    |> broadcast(actor)
  end

  @doc "Turns down a waiting phone or disconnects an approved one."
  def remove_phone(id, actor) do
    Repo.transact(fn ->
      case get_phone(id) do
        nil ->
          {:error, :not_found}

        phone ->
          phone = Repo.preload(phone, :member)
          journal("phone_removed", %{"name" => Member.display_name(phone.member)}, actor)
          Repo.delete(phone)
      end
    end)
    |> broadcast(actor)
  end

  @doc "Journal author for something a person did on their own phone."
  def self_actor(%Member{} = member), do: "#{Member.display_name(member)} (QR)"

  # Compared in Elixir because SQLite's lower() ignores umlauts.
  defp find_member_by_name(name) when name in [nil, ""], do: nil

  defp find_member_by_name(name) do
    Member |> Repo.all() |> Enum.find(&(normalize_name(&1.name) == normalize_name(name)))
  end

  defp normalize_name(name), do: name |> String.downcase() |> String.split() |> Enum.sort()

  @doc "Checks a member out of the event. They leave their crew."
  def check_out(%Member{} = member, actor) do
    Repo.transact(fn ->
      member = Repo.preload(member, [:team, :present_station], force: true)

      if member.present_station_id do
        if member.team,
          do:
            journal(
              "member_unplaced",
              %{"name" => Member.display_name(member), "team" => member.team.name},
              actor,
              team_id: member.team_id
            )

        journal(
          "member_checked_out",
          %{
            "name" => Member.display_name(member),
            "station" => station_name(member.present_station)
          },
          actor
        )
      end

      clear_leader(member)

      member
      |> Ecto.Changeset.change(present_station_id: nil, checked_in_at: nil, team_id: nil)
      |> Repo.update()
    end)
    |> broadcast(actor)
  end

  @doc "Places a member in a team's crew (nil: out of any crew). Checks them in if needed."
  def place_member(%Member{} = member, team_id, actor) do
    Repo.transact(fn -> {:ok, do_place(member, team_id, actor)} end) |> broadcast(actor)
  end

  @doc """
  Sets the complete crew of a team. With the option `:leader_id` also its
  leader, who has to be one of the crew (otherwise the team has none).
  """
  def set_crew(%Team{} = team, member_ids, actor, opts \\ []) do
    Repo.transact(fn ->
      wanted = MapSet.new(member_ids)

      for member <- Repo.all(from m in Member, where: m.team_id == ^team.id),
          not MapSet.member?(wanted, member.id) do
        do_place(member, nil, actor)
      end

      for member <- Repo.all(from m in Member, where: m.id in ^member_ids),
          member.team_id != team.id do
        do_place(member, team.id, actor)
      end

      if Keyword.has_key?(opts, :leader_id), do: set_leader(team.id, opts[:leader_id], actor)

      {:ok, Operations.get_team!(team.id)}
    end)
    |> broadcast(actor)
  end

  defp set_leader(team_id, leader_id, actor) do
    team = Operations.get_team!(team_id)
    leader = Enum.find(team.crew, &(&1.id == leader_id))

    if team.leader_id != (leader && leader.id) do
      team |> Ecto.Changeset.change(leader_id: leader && leader.id) |> Repo.update!()

      if leader do
        journal(
          "team_leader",
          %{"name" => Member.display_name(leader), "team" => team.name},
          actor,
          team_id: team.id
        )
      end
    end
  end

  # Somebody who leaves a crew no longer leads it.
  defp clear_leader(%Member{id: id}),
    do: Repo.update_all(from(t in Team, where: t.leader_id == ^id), set: [leader_id: nil])

  defp do_check_in(%Member{} = member, station_id, actor) do
    station = Repo.get(Station, station_id) || Repo.rollback(:station_not_found)

    if member.present_station_id == station.id do
      member
    else
      journal(
        "member_checked_in",
        %{"name" => Member.display_name(member), "station" => station_name(station)},
        actor
      )

      member
      |> Ecto.Changeset.change(
        present_station_id: station.id,
        checked_in_at: member.checked_in_at || DateTime.utc_now(:second)
      )
      |> Repo.update!()
    end
  end

  defp do_place(%Member{} = member, team_id, actor) do
    member = Repo.preload(member, [:team], force: true)
    team = team_id && (Repo.get(Team, team_id) || Repo.rollback(:team_not_found))

    member =
      cond do
        team == nil or member.present_station_id != nil ->
          member

        team.station_id != nil ->
          do_check_in(member, team.station_id, actor)

        station = Repo.one(from s in Station, order_by: [s.position], limit: 1) ->
          do_check_in(member, station.id, actor)

        true ->
          member
      end

    if member.team_id == team_id do
      member
    else
      if member.team,
        do:
          journal(
            "member_unplaced",
            %{"name" => Member.display_name(member), "team" => member.team.name},
            actor,
            team_id: member.team_id
          )

      if team,
        do:
          journal(
            "member_placed",
            %{"name" => Member.display_name(member), "team" => team.name},
            actor,
            team_id: team.id
          )

      clear_leader(member)
      member |> Ecto.Changeset.change(team_id: team_id) |> Repo.update!()
    end
  end

  defp station_name(nil), do: ""
  defp station_name(%Station{name: name}), do: name
end
