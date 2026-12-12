defmodule EmergencyResponseWeb.BoardComponents do
  @moduledoc "Function components for the operations board."
  use EmergencyResponseWeb, :html

  alias EmergencyResponse.Operations.{Member, Message, Team, TeamFeedback}
  alias EmergencyResponseWeb.Labels

  ## Modal

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :on_close, :string, default: "/"
  attr :wide, :boolean, default: false
  slot :inner_block, required: true
  slot :actions

  def modal(assigns) do
    ~H"""
    <div
      id={@id}
      class="fixed inset-0 z-[1000] flex items-end justify-center sm:items-center sm:p-4"
      phx-window-keydown={JS.patch(@on_close)}
      phx-key="escape"
      role="dialog"
      aria-modal="true"
      aria-labelledby={"#{@id}-title"}
    >
      <div
        class="ers-fade-in absolute inset-0 bg-black/50 backdrop-blur-[2px]"
        phx-click={JS.patch(@on_close)}
        aria-hidden="true"
      >
      </div>
      <div class={[
        "ers-pop-in relative flex max-h-[94dvh] w-full flex-col overflow-hidden rounded-t-2xl bg-base-100 shadow-2xl sm:rounded-2xl",
        if(@wide, do: "sm:max-w-4xl", else: "sm:max-w-xl")
      ]}>
        <div class="flex items-center justify-between gap-4 border-b border-base-300 px-5 py-3.5">
          <h2 id={"#{@id}-title"} class="text-base font-bold">{@title}</h2>
          <.link
            patch={@on_close}
            class="rounded-lg p-1.5 opacity-60 transition hover:bg-base-200 hover:opacity-100"
            aria-label={gettext("Close")}
          >
            <.icon name="hero-x-mark" class="size-5" />
          </.link>
        </div>
        <div class="overflow-y-auto px-5 py-4">
          {render_slot(@inner_block)}
        </div>
      </div>
    </div>
    """
  end

  ## Header stats

  attr :label, :string, required: true
  attr :value, :any, required: true
  attr :class, :string, default: ""
  attr :highlight, :boolean, default: false

  def stat(assigns) do
    ~H"""
    <div class={[
      "flex items-baseline gap-1.5 rounded-lg px-2.5 py-1 text-xs whitespace-nowrap",
      if(@highlight, do: "bg-red-600 text-white ers-pulse", else: "bg-base-200"),
      @class
    ]}>
      <span class="text-base font-bold tabular-nums leading-none">{@value}</span>
      <span class={if(@highlight, do: "opacity-90", else: "opacity-70")}>{@label}</span>
    </div>
    """
  end

  ## Teams

  attr :id, :string, required: true
  attr :team, Team, required: true
  attr :tz, :integer, default: 0
  attr :messages, :boolean, default: true, doc: "false if the crew's phones cannot be reached"

  def team_card(assigns) do
    ~H"""
    <article
      id={@id}
      class={[
        "group rounded-xl border border-l-4 border-base-300 bg-base-100 p-3 shadow-sm transition hover:shadow-md",
        Labels.team_status_border(@team.status)
      ]}
    >
      <div class="flex items-start justify-between gap-2">
        <div class="min-w-0">
          <div class="flex items-baseline gap-2">
            <.icon
              name={Labels.team_kind_icon(@team.kind)}
              class="size-4 shrink-0 self-center opacity-60"
            />
            <h3 class="truncate font-bold">{@team.name}</h3>
            <span :if={@team.callsign != ""} class="truncate font-mono text-xs opacity-60">
              {@team.callsign}
            </span>
          </div>
          <div class="mt-0.5 flex flex-wrap items-center gap-x-3 gap-y-0.5 text-xs opacity-70">
            <span
              :if={@team.leader}
              id={"leader-#{@team.id}"}
              class="inline-flex items-center gap-1 font-semibold"
              title={gettext("Leader")}
            >
              <.icon name="hero-user-micro" class="size-3.5" />{Member.display_name(@team.leader)}
            </span>
            <span :if={Team.strength(@team) > 0} class="inline-flex items-center gap-1">
              <.icon name="hero-user-group-micro" class="size-3.5" />{Team.strength(@team)}
            </span>
            <a
              :if={@team.phone != ""}
              href={"tel:#{@team.phone}"}
              class="inline-flex items-center gap-1 hover:underline"
            >
              <.icon name="hero-phone-micro" class="size-3.5" />{@team.phone}
            </a>
          </div>
        </div>
        <div class="flex shrink-0 items-center gap-1">
          <span class={[
            "rounded-md px-2 py-0.5 text-[11px] font-semibold uppercase tracking-wide",
            Labels.team_status_classes(@team.status)
          ]}>
            {Labels.team_status(@team.status)}
          </span>
          <.link
            patch={~p"/teams/#{@team.id}"}
            id={"edit-team-#{@team.id}"}
            class="rounded-md p-1 opacity-50 transition hover:bg-base-200 hover:opacity-100"
            aria-label={gettext("Edit team")}
          >
            <.icon name="hero-pencil-square" class="size-4" />
          </.link>
        </div>
      </div>

      <div
        :if={@team.incident}
        class="mt-2 flex items-center justify-between gap-2 rounded-lg bg-base-200 px-2 py-1.5 text-sm"
      >
        <.link patch={~p"/incidents/#{@team.incident.id}"} class="min-w-0 truncate hover:underline">
          <span class="font-mono font-bold">#{@team.incident.number}</span>
          {Labels.type_icon(@team.incident.type)} {Labels.incident_label(@team.incident)}
        </.link>
        <button
          type="button"
          id={"release-team-#{@team.id}"}
          phx-click="release_team"
          phx-value-id={@team.id}
          class="shrink-0 rounded-md px-1.5 py-0.5 text-xs font-medium opacity-70 transition hover:bg-base-300 hover:opacity-100"
          title={gettext("Release from incident")}
        >
          <.icon name="hero-arrow-uturn-left-micro" class="size-3.5" /> {gettext("Release")}
        </button>
      </div>
      <div
        :for={f <- @team.feedbacks}
        id={"feedback-#{f.id}"}
        class={[
          "ers-pop-in mt-2 flex items-start gap-2 rounded-lg border px-2 py-1.5 text-sm",
          if(f.kind == "support",
            do: "border-red-600 bg-red-600/15",
            else: "border-sky-600 bg-sky-600/10"
          )
        ]}
      >
        <div class="min-w-0 flex-1">
          <p class="font-semibold break-words">{Labels.feedback_text(f.kind, f.note)}</p>
          <p class="text-xs opacity-70">{f.author}</p>
        </div>
        <button
          type="button"
          id={"acknowledge-#{f.id}"}
          phx-click="acknowledge"
          phx-value-id={f.id}
          class="shrink-0 rounded-md bg-base-100 px-2 py-1 text-xs font-semibold shadow-sm transition hover:bg-base-300 active:scale-95"
        >
          {gettext("Seen")}
        </button>
      </div>
      <.link
        :for={m <- @team.messages}
        patch={~p"/teams/#{@team.id}/messages"}
        id={"pending-message-#{m.id}"}
        class="mt-2 block rounded-lg border border-dashed border-amber-500 px-2 py-1.5 text-xs transition hover:bg-amber-500/10"
      >
        <span class="line-clamp-2 font-medium">{m.text}</span>
        <span class="opacity-70">
          {Labels.clock(m.inserted_at, @tz)} · {gettext("not confirmed yet")}
        </span>
      </.link>
      <p :if={@team.note != ""} class="mt-1.5 text-xs italic opacity-70">{@team.note}</p>

      <div class="mt-2 flex items-stretch gap-1.5">
        <.link
          patch={~p"/teams/#{@team.id}/crew"}
          id={"crew-#{@team.id}"}
          class="flex min-w-0 flex-1 items-start gap-1.5 rounded-lg border border-dashed border-base-300 px-2 py-1.5 text-xs transition hover:border-base-content/40"
        >
          <.icon name="hero-users-micro" class="mt-px size-3.5 shrink-0 opacity-60" />
          <%= if @team.crew == [] do %>
            <span class="opacity-60">{gettext("Assign crew")}</span>
          <% else %>
            <span class="min-w-0">{Enum.map_join(@team.crew, ", ", &Member.display_name/1)}</span>
          <% end %>
        </.link>
        <.link
          :if={@messages}
          patch={~p"/teams/#{@team.id}/messages"}
          id={"messages-#{@team.id}"}
          class="grid shrink-0 place-items-center rounded-lg border border-base-300 px-2.5 transition hover:border-base-content/40"
          aria-label={gettext("Messages %{team}", team: @team.name)}
          title={gettext("Messages %{team}", team: @team.name)}
        >
          <.icon name="hero-chat-bubble-left-right-micro" class="size-4" />
        </.link>
      </div>

      <div class="mt-2.5 grid grid-cols-3 gap-1">
        <button
          :for={status <- Team.statuses()}
          type="button"
          id={"team-#{@team.id}-status-#{status}"}
          phx-click="team_status"
          phx-value-id={@team.id}
          phx-value-status={status}
          disabled={status == @team.status}
          class={[
            "truncate rounded-md px-1 py-1.5 text-[11px] font-medium transition active:scale-95",
            if(status == @team.status,
              do: [Labels.team_status_classes(status), "cursor-default shadow-inner"],
              else: "bg-base-200 hover:bg-base-300"
            )
          ]}
        >
          {Labels.team_status(status)}
        </button>
      </div>
    </article>
    """
  end

  ## Messages

  attr :form, :any, required: true
  attr :no, :integer, required: true
  attr :screen, :boolean, default: false, doc: "offer to show it on the big screen"

  def message_form(assigns) do
    ~H"""
    <.form for={@form} id={"message-form-#{@no}"} class="message-form" phx-submit="send_message">
      <.input
        field={@form[:text]}
        id={"message-text-#{@no}"}
        type="textarea"
        rows="3"
        maxlength="1000"
        label={gettext("Message")}
        phx-mounted={JS.focus()}
      />
      <.input
        :if={@screen}
        field={@form[:on_screen]}
        id={"message-screen-#{@no}"}
        type="checkbox"
        label={gettext("Also show on the big screen")}
      />
      <p class="mb-3 text-xs opacity-70">
        {gettext(
          "Only reaches phones in the firehouse Wi-Fi with the check-in page open. If it stays unconfirmed, use the radio."
        )}
      </p>
      <button
        type="submit"
        phx-disable-with={gettext("Saving…")}
        class="rounded-lg bg-red-600 px-5 py-2 font-semibold text-white shadow-sm transition hover:bg-red-700 active:scale-95"
      >
        {gettext("Send")}
      </button>
    </.form>
    """
  end

  attr :entry, :any, required: true, doc: "Message or TeamFeedback"
  attr :tz, :integer, required: true

  def thread_entry(%{entry: %Message{}} = assigns) do
    ~H"""
    <li id={"thread-message-#{@entry.id}"} class="ml-10 rounded-lg bg-base-200 px-3 py-2 text-sm">
      <p class="break-words whitespace-pre-line">{@entry.text}</p>
      <p class="mt-0.5 text-xs opacity-70">
        {Labels.clock(@entry.inserted_at, @tz)} {@entry.author} ·
        <%= if @entry.receipts == [] do %>
          {gettext("not confirmed yet")}
        <% else %>
          ✓ {gettext("understood")}: {Enum.map_join(@entry.receipts, ", ", & &1.name)}
        <% end %>
      </p>
    </li>
    """
  end

  def thread_entry(%{entry: %TeamFeedback{}} = assigns) do
    ~H"""
    <li
      id={"thread-feedback-#{@entry.id}"}
      class={[
        "mr-10 flex items-start gap-2 rounded-lg px-3 py-2 text-sm",
        if(@entry.kind == "support", do: "bg-red-600/15", else: "bg-sky-600/15")
      ]}
    >
      <div class="min-w-0 flex-1">
        <p class="break-words whitespace-pre-line" phx-no-format>{Labels.feedback_text(@entry.kind, @entry.note)}</p>
        <p class="mt-0.5 text-xs opacity-70">
          {Labels.clock(@entry.inserted_at, @tz)} {@entry.author}
        </p>
      </div>
      <button
        :if={is_nil(@entry.acknowledged_at)}
        type="button"
        id={"thread-acknowledge-#{@entry.id}"}
        phx-click="acknowledge"
        phx-value-id={@entry.id}
        class="shrink-0 rounded-md bg-base-100 px-2 py-1 text-xs font-semibold shadow-sm transition hover:bg-base-300 active:scale-95"
      >
        {gettext("Seen")}
      </button>
    </li>
    """
  end

  attr :station, :map, required: true
  attr :report, :any, required: true, doc: "latest StationReport or nil"
  attr :now, DateTime, required: true
  attr :tz, :integer, required: true

  @doc "Numbers last reported by the other command post; amber once over an hour old."
  def report_badge(assigns) do
    ~H"""
    <.link
      navigate={~p"/report/receive?station=#{@station.id}"}
      id={"report-badge-#{@station.id}"}
      class={[
        "rounded-md px-1.5 py-0.5 text-xs font-medium transition hover:bg-base-300",
        (is_nil(@report) or DateTime.diff(@now, @report.reported_at, :minute) > 60) &&
          "bg-amber-500/20"
      ]}
      title={gettext("Record report")}
    >
      <.icon name="hero-phone-arrow-down-left-micro" class="size-3.5" />
      <%= if @report do %>
        {@report.present} AdF, {@report.free} {gettext("free")} · {Labels.clock(
          @report.reported_at,
          @tz
        )}
      <% else %>
        {gettext("No report yet")}
      <% end %>
    </.link>
    """
  end

  ## Incidents

  attr :id, :string, required: true
  attr :incident, :map, required: true
  attr :teams, :list, required: true, doc: "all teams, for the assign menu"
  attr :now, DateTime, required: true
  attr :tz, :integer, required: true
  attr :show_map, :boolean, default: true

  def incident_card(assigns) do
    assigns =
      assign(assigns,
        assignable: Enum.reject(assigns.teams, &(&1.incident_id == assigns.incident.id)),
        done?: assigns.incident.status == "done"
      )

    ~H"""
    <article
      id={@id}
      class={[
        "rounded-xl border border-l-[6px] border-base-300 bg-base-100 p-3.5 shadow-sm transition hover:shadow-md",
        if(@done?,
          do: "border-l-zinc-400 opacity-70",
          else: Labels.priority_border(@incident.priority)
        )
      ]}
    >
      <div class="flex flex-wrap items-center gap-x-2 gap-y-1 text-xs">
        <span class="font-mono text-sm font-bold">#{@incident.number}</span>
        <span
          :if={!@done?}
          class={[
            "rounded px-1.5 py-0.5 font-semibold",
            Labels.priority_classes(@incident.priority)
          ]}
        >
          {Labels.priority(@incident.priority)}
        </span>
        <span class="opacity-70">
          {Labels.type_icon(@incident.type)} {Labels.incident_type(@incident.type)}
        </span>
        <span class={[
          "rounded px-1.5 py-0.5 font-semibold uppercase tracking-wide",
          Labels.incident_status_classes(@incident.status)
        ]}>
          {Labels.incident_status(@incident.status)}
        </span>
        <span
          class="ml-auto tabular-nums opacity-60"
          title={Labels.date_time(@incident.inserted_at, @tz)}
        >
          {Labels.clock(@incident.inserted_at, @tz)}
          <%= if @done? do %>
            – {Labels.clock(@incident.closed_at, @tz)}
          <% else %>
            · {Labels.age(@incident.inserted_at, @now)}
          <% end %>
        </span>
      </div>

      <.link patch={~p"/incidents/#{@incident.id}"} class="mt-1.5 block">
        <h3 class="text-[15px] font-semibold leading-snug hover:underline">
          {Labels.incident_label(@incident)}
        </h3>
      </.link>

      <div :if={@incident.address != ""} class="mt-1 flex items-center gap-1 text-sm opacity-80">
        <.icon name="hero-map-pin-micro" class="size-4 shrink-0" />
        <span class="truncate">{@incident.address}</span>
        <button
          :if={@show_map && @incident.lat}
          type="button"
          id={"locate-#{@incident.id}"}
          phx-click="locate"
          phx-value-id={@incident.id}
          class="shrink-0 rounded px-1 text-xs font-medium text-sky-700 hover:underline dark:text-sky-400"
        >
          {gettext("Map")}
        </button>
      </div>
      <p :if={@incident.contact != ""} class="mt-0.5 flex items-center gap-1 text-xs opacity-70">
        <.icon name="hero-phone-micro" class="size-3.5 shrink-0" />{@incident.contact}
      </p>
      <p :if={@incident.description != ""} class="mt-1.5 line-clamp-2 text-sm opacity-80">
        {@incident.description}
      </p>

      <div :if={@incident.teams != []} class="mt-2 flex flex-wrap gap-1.5">
        <span
          :for={team <- @incident.teams}
          class="inline-flex items-center gap-1.5 rounded-full bg-base-200 py-0.5 pr-2.5 pl-2 text-xs font-medium"
          title={Labels.team_status(team.status)}
        >
          <span class={["size-2 rounded-full", Labels.team_status_dot(team.status)]}></span>
          {team.name}
          <span class="opacity-60">{Labels.team_status(team.status)}</span>
        </span>
      </div>

      <div class="mt-3 flex flex-wrap items-center gap-1.5">
        <form
          :if={!@done? && @assignable != []}
          id={"assign-form-#{@incident.id}"}
          phx-change="assign_team"
          class="contents"
        >
          <input type="hidden" name="incident_id" value={@incident.id} />
          <select
            name="team_id"
            id={"assign-select-#{@incident.id}"}
            class="h-8 max-w-[13rem] cursor-pointer rounded-lg border border-base-300 bg-base-100 px-2 text-xs font-medium transition hover:border-base-content/40"
          >
            <option value="">+ {gettext("Assign team")}</option>
            <option :for={team <- @assignable} value={team.id}>
              {team.name} – {Labels.team_status(team.status)}{if team.incident,
                do: " (##{team.incident.number})"}
            </option>
          </select>
        </form>
        <button
          :for={step <- Labels.incident_next_steps(@incident.status)}
          type="button"
          id={"incident-#{@incident.id}-#{step}"}
          phx-click="incident_status"
          phx-value-id={@incident.id}
          phx-value-status={step}
          data-confirm={
            step == "done" && @incident.teams != [] &&
              gettext("Close incident? Assigned teams will be released as available.")
          }
          class={[
            "h-8 rounded-lg px-3 text-xs font-semibold transition active:scale-95",
            if(step == "done",
              do: "bg-emerald-600 text-white hover:bg-emerald-700",
              else: "bg-base-200 hover:bg-base-300"
            )
          ]}
        >
          {Labels.incident_step_label(step)}
        </button>
      </div>
    </article>
    """
  end

  ## Journal

  attr :id, :string, required: true
  attr :entry, :map, required: true
  attr :tz, :integer, required: true

  def journal_item(assigns) do
    ~H"""
    <li id={@id} class="flex gap-3 px-4 py-2 text-sm">
      <time
        class="shrink-0 pt-px font-mono text-xs tabular-nums opacity-60"
        datetime={DateTime.to_iso8601(@entry.inserted_at)}
      >
        {Labels.clock(@entry.inserted_at, @tz)}
      </time>
      <div class="min-w-0 flex-1">
        <%= if @entry.event == "note" do %>
          <p class="font-medium whitespace-pre-line break-words" phx-no-format><.icon name="hero-chat-bubble-left-micro" class="mr-0.5 size-3.5 text-sky-600" /> {Labels.journal_text(@entry)}</p>
        <% else %>
          <p class="break-words opacity-80">{Labels.journal_text(@entry)}</p>
        <% end %>
        <p :if={@entry.author != ""} class="text-[11px] opacity-50">{@entry.author}</p>
      </div>
      <.link
        :if={@entry.incident_id && @entry.event not in ["incident_deleted"]}
        patch={~p"/incidents/#{@entry.incident_id}"}
        class="shrink-0 self-start rounded p-0.5 opacity-40 transition hover:opacity-100"
        aria-label={gettext("Open incident")}
      >
        <.icon name="hero-arrow-top-right-on-square-micro" class="size-4" />
      </.link>
    </li>
    """
  end
end
