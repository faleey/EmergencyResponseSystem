defmodule EmergencyResponseWeb.BoardLive.MessageDialog do
  @moduledoc """
  Dialogs for messages to a unit or one person and for announcements.
  """
  use EmergencyResponseWeb, :html

  import EmergencyResponseWeb.BoardComponents
  import EmergencyResponseWeb.BoardLive.Helpers

  alias EmergencyResponse.{Messaging, Operations, Personnel}
  alias EmergencyResponse.Operations.{Member, Team}
  alias EmergencyResponseWeb.Labels

  ## Opening and live updates

  def open(socket, :messages, %{"id" => id}) do
    case id |> parse_int() |> Operations.get_team() do
      nil ->
        gone(socket, gettext("This team no longer exists."))

      team ->
        socket
        |> assign(page_title: gettext("Messages %{team}", team: team.name), editing: team)
        |> assign(thread: Messaging.team_thread(team.id))
        |> new_message_form()
    end
  end

  def open(socket, :member_messages, %{"id" => id}) do
    case id |> parse_int() |> Personnel.get_member() do
      nil ->
        gone(socket, gettext("This person is no longer in the list."))

      member ->
        socket
        |> assign(page_title: Member.display_name(member), editing: member)
        |> assign(thread: Messaging.member_messages(member.id))
        |> new_message_form()
    end
  end

  def open(socket, :announcements, _params) do
    socket
    |> assign(page_title: gettext("Announcement"), editing: nil)
    |> new_message_form()
  end

  def refresh(%{assigns: %{live_action: :messages, editing: %Team{id: id}}} = socket) do
    case Operations.get_team(id) do
      nil -> socket
      team -> assign(socket, editing: team, thread: Messaging.team_thread(id))
    end
  end

  def refresh(%{assigns: %{live_action: :member_messages, editing: %Member{id: id}}} = socket) do
    case Personnel.get_member(id) do
      nil -> socket
      member -> assign(socket, editing: member, thread: Messaging.member_messages(id))
    end
  end

  def refresh(socket), do: socket

  ## Events

  def handle_event("send_message", %{"message" => params}, socket) do
    case Messaging.send_message(socket.assigns.editing, params, socket.assigns.actor) do
      {:ok, _} -> {:noreply, new_message_form(socket)}
      {:error, changeset} -> {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  def handle_event("end_announcement", %{"id" => id}, socket) do
    _ = Messaging.end_announcement(parse_int(id), socket.assigns.actor)
    {:noreply, socket}
  end

  ## Helpers

  # A new form id empties the text field, even while it has the focus.
  defp new_message_form(socket) do
    socket
    |> assign(form: to_form(Messaging.change_message()))
    |> update(:message_form_no, &(&1 + 1))
  end

  ## Templates

  attr :form, :any, required: true
  attr :editing, :any, required: true
  attr :tz_offset, :integer, required: true
  attr :message_form_no, :integer, required: true
  attr :thread, :list, required: true

  def team_messages_modal(assigns) do
    ~H"""
    <.modal
      id="messages-modal"
      title={gettext("Messages %{team}", team: @editing.name)}
    >
      <p
        :if={@editing.crew == []}
        id="messages-no-crew"
        class="mb-3 rounded-lg bg-amber-500/20 p-3 text-sm"
      >
        {gettext("This unit has no crew yet, so nobody will see the message on their phone.")}
      </p>
      <.message_form form={@form} no={@message_form_no} />
      <ul id="thread" class="mt-4 space-y-2">
        <.thread_entry :for={entry <- @thread} entry={entry} tz={@tz_offset} />
      </ul>
      <p :if={@thread == []} class="text-center text-sm opacity-70">{gettext("No messages yet")}</p>
    </.modal>
    """
  end

  attr :form, :any, required: true
  attr :editing, :any, required: true
  attr :tz_offset, :integer, required: true
  attr :message_form_no, :integer, required: true
  attr :thread, :list, required: true
  attr :present_members, :list, required: true

  def member_messages_modal(assigns) do
    ~H"""
    <.modal
      id="member-messages-modal"
      title={gettext("Messages %{team}", team: Member.display_name(@editing))}
      on_close="/announcements"
    >
      <p
        :if={!Enum.any?(@present_members, &(&1.id == @editing.id))}
        id="member-not-here"
        class="mb-3 rounded-lg bg-amber-500/20 p-3 text-sm"
      >
        {gettext("Not checked in here, so the message will not be seen for now.")}
      </p>
      <.message_form form={@form} no={@message_form_no} />
      <ul id="member-thread" class="mt-4 space-y-2">
        <.thread_entry :for={entry <- @thread} entry={entry} tz={@tz_offset} />
      </ul>
      <p :if={@thread == []} class="text-center text-sm opacity-70">{gettext("No messages yet")}</p>
    </.modal>
    """
  end

  attr :form, :any, required: true
  attr :tz_offset, :integer, required: true
  attr :message_form_no, :integer, required: true
  attr :present_members, :list, required: true
  attr :announcements, :list, required: true
  attr :unconfirmed_member_ids, :list, required: true

  def announcements_modal(assigns) do
    ~H"""
    <.modal
      id="announcements-modal"
      title={gettext("Messages")}
    >
      <h3 class="mb-1 font-bold">{gettext("Announcement to everybody")}</h3>
      <.message_form form={@form} no={@message_form_no} screen />
      <ul id="announcements" class="mt-4 space-y-2">
        <li
          :for={a <- @announcements}
          id={"announcement-#{a.id}"}
          class="flex items-start gap-3 rounded-lg border border-amber-500 bg-amber-500/10 px-3 py-2 text-sm"
        >
          <div class="min-w-0 flex-1">
            <p class="font-semibold break-words whitespace-pre-line">{a.text}</p>
            <p
              class="mt-0.5 text-xs opacity-70"
              title={Enum.map_join(a.receipts, ", ", & &1.name)}
            >
              {Labels.clock(a.inserted_at, @tz_offset)} {a.author} · {gettext(
                "understood by %{count}",
                count: length(a.receipts)
              )}
              <span :if={a.on_screen}>· {gettext("on the big screen")}</span>
            </p>
          </div>
          <button
            type="button"
            id={"end-announcement-#{a.id}"}
            phx-click="end_announcement"
            phx-value-id={a.id}
            class="ers-btn-outline shrink-0"
          >
            {gettext("End")}
          </button>
        </li>
      </ul>

      <h3 class="mt-5 mb-2 border-t border-base-300 pt-4 font-bold">{gettext("To one person")}</h3>
      <p :if={@present_members == []} class="text-sm opacity-70">
        {gettext("Nobody checked in here.")}
      </p>
      <div id="message-members" class="flex flex-wrap gap-1.5">
        <.link
          :for={m <- @present_members}
          patch={~p"/members/#{m.id}/messages"}
          id={"message-member-#{m.id}"}
          class={[
            "rounded-lg border px-3 py-2 text-sm font-medium transition hover:border-red-600",
            if(m.id in @unconfirmed_member_ids,
              do: "border-amber-500 bg-amber-500/15",
              else: "border-base-300"
            )
          ]}
        >
          {Member.display_name(m)}
          <span :if={m.id in @unconfirmed_member_ids} class="block text-xs font-normal opacity-70">
            {gettext("not confirmed yet")}
          </span>
        </.link>
      </div>
    </.modal>
    """
  end
end
