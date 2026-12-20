defmodule EmergencyResponse.Messaging do
  @moduledoc """
  What the command post and the crews' phones tell each other: messages and their
  confirmation in one direction, feedback from the crews in the other.

  Writes follow the same pattern as in `EmergencyResponse.Operations`.
  """
  import Ecto.Query, warn: false

  import EmergencyResponse.Operations.Changes,
    only: [broadcast: 2, broadcast: 3, journal: 3, journal: 4]

  alias EmergencyResponse.{Operations, Personnel, Push, Repo}
  alias EmergencyResponse.Operations.{Member, Message, MessageReceipt, Team, TeamFeedback}

  ## Feedback from crews

  @doc """
  Feedback a checked-in member sends for their team from their phone:
  `"en_route"`/`"on_site"` set the team's status, `"message"`, `"finished"` and
  `"support"` stay on the board until acknowledged.

  "Finished" also releases the team, and closes the incident when no other team
  is assigned to it any more. If the settings leave closing to the command post,
  the last team stays assigned until it does so.

  `seen_incident_id` is the incident the phone showed. Everything but a message is about
  that job: if the team has been sent to another one since, nothing is saved and
  `{:error, :other_incident}` is returned. A message is always delivered.
  """
  def crew_feedback(%Member{id: id}, kind, note \\ "", seen_incident_id \\ nil) do
    Repo.transact(fn ->
      # Read fresh: the command post may just have moved this person or their team.
      member = Personnel.get_member(id)
      team = member && member.present_station_id && member.team

      cond do
        is_nil(team) or team == false ->
          {:error, :no_team}

        kind != "message" and is_nil(team.incident_id) ->
          {:error, :no_incident}

        kind != "message" and team.incident_id != seen_incident_id ->
          {:error, :other_incident}

        kind in ["en_route", "on_site"] ->
          actor = Personnel.self_actor(member)
          {:ok, {Operations.report_status(team, kind, actor), actor, %{}}}

        true ->
          insert_feedback(team, kind, note, Personnel.self_actor(member))
      end
    end)
    |> case do
      {:ok, {result, actor, meta}} -> broadcast({:ok, result}, actor, meta)
      error -> error
    end
  end

  defp insert_feedback(team, kind, note, actor) do
    with {:ok, feedback} <-
           %TeamFeedback{team_id: team.id, incident_id: team.incident_id, author: actor}
           |> TeamFeedback.changeset(%{"kind" => kind, "note" => note})
           |> Repo.insert() do
      journal(
        "team_feedback",
        %{"name" => team.name, "kind" => kind, "note" => feedback.note},
        actor,
        team_id: team.id,
        incident_id: team.incident_id
      )

      if kind == "finished", do: Operations.finish_job(team, actor)

      {:ok, {feedback, actor, %{feedback: %{team: team.name, kind: kind, note: feedback.note}}}}
    end
  end

  @doc "The command post has seen the feedback; the crew sees that on the phone."
  def acknowledge_feedback(id, actor) when is_integer(id) do
    case Repo.get(TeamFeedback, id) do
      nil ->
        {:error, :not_found}

      feedback ->
        feedback
        |> Ecto.Changeset.change(acknowledged_at: DateTime.utc_now(:second))
        |> Repo.update()
        |> broadcast(actor)
    end
  end

  def acknowledge_feedback(_, _), do: {:error, :not_found}

  @doc "The team's latest feedback including acknowledged ones, for the crew's phone."
  def recent_feedback(team_id, limit \\ 5) do
    TeamFeedback
    |> where([f], f.team_id == ^team_id)
    |> order_by([f], desc: f.id)
    |> limit(^limit)
    |> Repo.all()
  end

  ## Messages from the command post

  def change_message(attrs \\ %{}), do: Message.changeset(%Message{}, attrs)

  @doc """
  Sends a message to a `%Team{}`'s crew, to a single `%Member{}` or, with `nil`,
  an announcement to everybody.
  """
  def send_message(target, attrs, actor) do
    {team, member} =
      case target do
        %Team{} = team -> {team, nil}
        %Member{} = member -> {nil, member}
        nil -> {nil, nil}
      end

    to = if member, do: Member.display_name(member), else: team && team.name

    Repo.transact(fn ->
      with {:ok, message} <-
             %Message{
               team_id: team && team.id,
               member_id: member && member.id,
               author: actor || ""
             }
             |> Message.changeset(attrs)
             |> Repo.insert() do
        params = %{"text" => message.text, "team" => to}

        journal("message_sent", params, actor,
          team_id: team && team.id,
          incident_id: team && team.incident_id
        )

        Push.queue({:message, message.id})
        {:ok, message}
      end
    end)
    |> case do
      {:ok, message} = ok ->
        broadcast(ok, actor, %{message: Map.take(message, [:team_id, :member_id])})

      error ->
        error
    end
  end

  @doc "Announcements that have not been ended, latest first."
  def active_announcements do
    Message
    |> where([m], is_nil(m.team_id) and is_nil(m.member_id) and is_nil(m.ended_at))
    |> order_by([m], desc: m.id)
    |> preload(:receipts)
    |> Repo.all()
  end

  def end_announcement(id, actor) when is_integer(id) do
    Repo.transact(fn ->
      case Repo.get(Message, id) do
        %Message{team_id: nil, member_id: nil, ended_at: nil} = message ->
          journal("announcement_ended", %{"text" => message.text}, actor)
          message |> Ecto.Changeset.change(ended_at: DateTime.utc_now(:second)) |> Repo.update()

        _ ->
          {:error, :not_found}
      end
    end)
    |> broadcast(actor)
  end

  def end_announcement(_, _), do: {:error, :not_found}

  @doc """
  A checked-in member has understood a message to them or their team, or an announcement.
  For a team's message the first confirmation counts for the crew and is journaled.
  """
  def confirm_message(%Member{id: id}, message_id) when is_integer(message_id) do
    member = Personnel.get_member(id)
    message = Message |> preload(:receipts) |> Repo.get(message_id)

    cond do
      is_nil(member) or is_nil(member.present_station_id) or is_nil(message) ->
        {:error, :not_found}

      message.team_id != nil and message.team_id != member.team_id ->
        {:error, :not_found}

      message.member_id not in [nil, member.id] ->
        {:error, :not_found}

      Enum.any?(message.receipts, &(&1.member_id == member.id)) ->
        {:ok, message}

      true ->
        insert_receipt(message, member)
    end
  end

  def confirm_message(_, _), do: {:error, :not_found}

  defp insert_receipt(message, member) do
    actor = Personnel.self_actor(member)

    Repo.transact(fn ->
      Repo.insert!(
        %MessageReceipt{
          message_id: message.id,
          member_id: member.id,
          name: Member.display_name(member)
        },
        on_conflict: :nothing,
        conflict_target: [:message_id, :member_id]
      )

      cond do
        message.member_id ->
          params = %{"team" => Member.display_name(member), "text" => message.text}
          journal("message_confirmed", params, actor)

        message.team_id && message.receipts == [] ->
          journal(
            "message_confirmed",
            %{"team" => member.team.name, "text" => message.text},
            actor,
            team_id: member.team_id,
            incident_id: member.team.incident_id
          )

        true ->
          :ok
      end

      {:ok, message}
    end)
    |> broadcast(actor)
  end

  @doc "Messages to a single member, latest first."
  def member_messages(member_id, limit \\ 50) do
    Message
    |> where([m], m.member_id == ^member_id)
    |> order_by([m], desc: m.id)
    |> limit(^limit)
    |> preload(:receipts)
    |> Repo.all()
  end

  @doc "Ids of members with a message they have not confirmed yet (repeated per message)."
  def unconfirmed_member_ids do
    Repo.all(
      from m in Message,
        left_join: r in assoc(m, :receipts),
        where: not is_nil(m.member_id) and is_nil(r.id),
        select: m.member_id
    )
  end

  @doc "Messages to a team and its feedback, latest first."
  def team_thread(team_id, limit \\ 50) do
    messages =
      Message
      |> where([m], m.team_id == ^team_id)
      |> order_by([m], desc: m.id)
      |> limit(^limit)
      |> preload(:receipts)
      |> Repo.all()

    (messages ++ recent_feedback(team_id, limit))
    |> Enum.sort_by(&DateTime.to_unix(&1.inserted_at), :desc)
    |> Enum.take(limit)
  end
end
