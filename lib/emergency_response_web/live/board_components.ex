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
      phx-hook="Dialog"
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
      <div
        data-dialog-panel
        tabindex="-1"
        class={[
          "ers-pop-in relative flex max-h-[94dvh] w-full flex-col overflow-hidden rounded-t-2xl bg-base-100 shadow-2xl sm:rounded-2xl",
          if(@wide, do: "sm:max-w-4xl", else: "sm:max-w-xl")
        ]}
      >
        <div class="flex items-center justify-between gap-4 border-b border-base-300 px-5 py-3.5">
          <h2 id={"#{@id}-title"} class="text-base font-bold">{@title}</h2>
          <.link
            patch={@on_close}
            class="ers-tap -mr-2 grid place-items-center rounded-lg opacity-70 transition hover:bg-base-200 hover:opacity-100"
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

  ## Changes by others while a dialog is open

  attr :items, :list, required: true, doc: "`{field, label, the other value or nil}`"

  @doc "Fields somebody else has changed as well. Sends `use_theirs` to keep the other entry."
  def conflicts(assigns) do
    ~H"""
    <div
      :if={@items != []}
      id="conflicts"
      role="alert"
      class="basis-full rounded-lg border border-amber-500 bg-amber-500/10 px-3 py-2 text-sm"
    >
      <p class="font-semibold">
        {gettext("Somebody else has changed this as well. Saving replaces it with your entry.")}
      </p>
      <ul class="max-h-32 overflow-y-auto">
        <li
          :for={{field, label, value} <- @items}
          id={"conflict-#{field}"}
          class="flex items-center gap-2"
        >
          <span class="min-w-0 flex-1 break-words">
            {label}<span :if={value}>: {value}</span>
          </span>
          <button
            type="button"
            id={"use-theirs-#{field}"}
            phx-click="use_theirs"
            phx-value-field={field}
            class="ers-btn-outline shrink-0"
          >
            {gettext("Keep theirs")}
          </button>
        </li>
      </ul>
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
      <span class={!@highlight && "opacity-70"}>{@label}</span>
    </div>
    """
  end

  ## Teams

  attr :id, :string, required: true
  attr :team, Team, required: true
  attr :open, :boolean, default: false, doc: "shows details and the status buttons"
  attr :tz, :integer, default: 0

  @doc """
  A unit as one line with its incident, so that all units fit on the screen.
  Tapping it opens the rest. What the command post has to react to (feedback,
  unconfirmed messages) is always visible.
  """
  def team_card(assigns) do
    ~H"""
    <article
      id={@id}
      aria-label={@team.name}
      class={[
        "rounded-xl border bg-base-100 shadow-sm transition",
        if(@open, do: "border-base-content/40", else: "border-base-300 hover:border-base-content/30")
      ]}
    >
      <button
        type="button"
        id={"toggle-team-#{@team.id}"}
        phx-click="toggle_team"
        phx-value-id={@team.id}
        aria-expanded={to_string(@open)}
        class="ers-tap flex w-full items-center gap-2 px-2.5 text-left"
      >
        <.icon name={Labels.team_kind_icon(@team.kind)} class="size-4 shrink-0 opacity-70" />
        <span class="min-w-0 flex-1 truncate font-bold" title={@team.name}>{@team.name}</span>
        <span
          :if={Team.strength(@team) > 0}
          class="inline-flex shrink-0 items-center gap-0.5 text-xs opacity-70"
          title={gettext("Crew")}
        >
          <.icon name="hero-user-group-micro" class="size-3.5" />
          <span class="sr-only">{gettext("Crew")}</span>{Team.strength(@team)}
        </span>
        <span class={[
          "shrink-0 rounded-md px-2 py-0.5 text-xs font-semibold",
          Labels.team_status_classes(@team.status)
        ]}>
          {Labels.team_status(@team.status)}
        </span>
        <.icon
          name="hero-chevron-down-micro"
          class={["size-4 shrink-0 opacity-70 transition", @open && "rotate-180"]}
        />
      </button>

      <.link
        :if={@team.incident}
        patch={~p"/incidents/#{@team.incident.id}"}
        class="-mt-1.5 block truncate px-2.5 pt-0.5 pb-2.5 text-sm hover:underline"
      >
        → <span class="font-mono font-bold">#{@team.incident.number}</span>
        {Labels.type_icon(@team.incident.type)} {Labels.incident_label(@team.incident)}
      </.link>
      <div
        :for={f <- @team.feedbacks}
        id={"feedback-#{f.id}"}
        class={[
          "ers-pop-in mx-2.5 mb-2.5 flex items-center gap-2 rounded-lg border px-2 py-1.5 text-sm",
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
          class="shrink-0 ers-tap rounded-lg bg-base-100 px-3 text-sm font-semibold shadow-sm transition hover:bg-base-300 active:scale-95"
        >
          {gettext("Seen")}
        </button>
      </div>
      <.link
        :for={m <- @team.messages}
        patch={~p"/teams/#{@team.id}/messages"}
        id={"pending-message-#{m.id}"}
        class="mx-2.5 mb-2.5 block rounded-lg border border-dashed border-amber-500 px-2 py-1.5 text-xs transition hover:bg-amber-500/10"
      >
        <span class="line-clamp-2 font-medium">{m.text}</span>
        <span class="opacity-70">
          {Labels.clock(m.inserted_at, @tz)} · {gettext("not confirmed yet")}
        </span>
      </.link>

      <div
        :if={@open}
        id={"team-details-#{@team.id}"}
        class="space-y-2 border-t border-base-300 p-2.5"
      >
        <div class="grid grid-cols-3 gap-1">
          <button
            :for={status <- Team.statuses()}
            type="button"
            id={"team-#{@team.id}-status-#{status}"}
            phx-click={status != @team.status && "team_status"}
            phx-value-id={@team.id}
            phx-value-status={status}
            aria-pressed={to_string(status == @team.status)}
            class={[
              "ers-tap rounded-lg px-1 text-xs leading-tight font-medium transition active:scale-95",
              if(status == @team.status,
                do: [Labels.team_status_classes(status), "cursor-default shadow-inner"],
                else: "bg-base-200 hover:bg-base-300"
              )
            ]}
          >
            {Labels.team_status(status)}
          </button>
        </div>
        <div class="flex items-stretch gap-1.5">
          <.link
            patch={~p"/teams/#{@team.id}/crew"}
            id={"crew-#{@team.id}"}
            class="ers-tap flex min-w-0 flex-1 items-center gap-1.5 rounded-lg border border-dashed border-base-300 px-2 py-1.5 text-xs transition hover:border-base-content/40"
          >
            <.icon name="hero-users-micro" class="size-3.5 shrink-0 opacity-70" />
            <%= if @team.crew == [] do %>
              <span class="opacity-70">{gettext("Assign crew")}</span>
            <% else %>
              <span class="min-w-0">{Enum.map_join(@team.crew, ", ", &Member.display_name/1)}</span>
            <% end %>
          </.link>
          <.link
            patch={~p"/teams/#{@team.id}/messages"}
            id={"messages-#{@team.id}"}
            class="ers-tap grid shrink-0 place-items-center rounded-lg border border-base-300 px-2.5 transition hover:border-base-content/40"
            aria-label={gettext("Messages %{team}", team: @team.name)}
            title={gettext("Messages %{team}", team: @team.name)}
          >
            <.icon name="hero-chat-bubble-left-right-micro" class="size-4" />
          </.link>
        </div>

        <p
          :if={@team.leader || @team.phone != "" || show_callsign?(@team)}
          class="flex flex-wrap items-center gap-x-3 text-sm"
        >
          <span :if={show_callsign?(@team)} title={gettext("Call sign")} class="font-mono opacity-70">
            <span class="sr-only">{gettext("Call sign")}</span>
            {@team.callsign}
          </span>
          <span
            :if={@team.leader}
            id={"leader-#{@team.id}"}
            class="inline-flex items-center gap-1 font-semibold"
            title={gettext("Leader")}
          >
            <.icon name="hero-user-micro" class="size-3.5" />
            <span class="sr-only">{gettext("Leader")}</span>{Member.display_name(@team.leader)}
          </span>
          <a
            :if={@team.phone != ""}
            href={"tel:#{@team.phone}"}
            class="ers-tap inline-flex items-center gap-1 hover:underline"
          >
            <.icon name="hero-phone-micro" class="size-3.5" />{@team.phone}
          </a>
        </p>
        <p :if={@team.note != ""} class="text-sm italic opacity-70">{@team.note}</p>
        <div class="flex gap-1.5">
          <button
            :if={@team.incident}
            type="button"
            id={"release-team-#{@team.id}"}
            phx-click="release_team"
            phx-value-id={@team.id}
            class="ers-btn-outline flex-1 justify-center"
            title={gettext("Release from incident")}
          >
            <.icon name="hero-arrow-uturn-left-micro" class="size-4" />
            {gettext("Release")}
          </button>
          <.link
            patch={~p"/teams/#{@team.id}"}
            id={"edit-team-#{@team.id}"}
            class="ers-btn-outline flex-1 justify-center"
          >
            <.icon name="hero-pencil-square-micro" class="size-4" /> {gettext("Edit")}
          </.link>
        </div>
      </div>
    </article>
    """
  end

  # Names like "1 TLF" already contain the call sign.
  defp show_callsign?(%Team{callsign: callsign, name: name}),
    do: callsign != "" and callsign not in String.split(name)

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
        <%= if EmergencyResponse.internet?() do %>
          {gettext(
            "Only reaches phones that are online with the check-in page open. If it stays unconfirmed, use the radio."
          )}
        <% else %>
          {gettext(
            "Only reaches phones in the firehouse Wi-Fi with the check-in page open. If it stays unconfirmed, use the radio."
          )}
        <% end %>
      </p>
      <.button type="submit" phx-disable-with={gettext("Saving…")}>
        {gettext("Send")}
      </.button>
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

  ## Incidents

  attr :id, :string, required: true
  attr :incident, :map, required: true
  attr :teams, :list, required: true, doc: "all teams, for the assign menu"
  attr :now, DateTime, required: true
  attr :tz, :integer, required: true
  attr :show_map, :boolean, default: true
  attr :compact, :boolean, default: false, doc: "one line per incident, tapping it opens the card"
  attr :open, :boolean, default: false, doc: "this one is opened in the compact list"

  def incident_card(%{compact: true, open: false} = assigns) do
    ~H"""
    <article
      id={@id}
      aria-label={"##{@incident.number} #{Labels.incident_label(@incident)}"}
      class={[
        "rounded-lg border border-l-[6px] border-base-300 bg-base-100 shadow-sm transition hover:border-base-content/30",
        if(@incident.status == "done",
          do: "border-l-zinc-400 opacity-90",
          else: Labels.priority_border(@incident.priority)
        )
      ]}
    >
      <button
        type="button"
        id={"toggle-incident-#{@incident.id}"}
        phx-click="toggle_incident"
        phx-value-id={@incident.id}
        aria-expanded="false"
        class="ers-tap flex w-full items-center gap-2 px-2.5 py-1 text-left text-sm"
      >
        <span class="shrink-0 font-mono font-bold">#{@incident.number}</span>
        <.priority_mark :if={@incident.status != "done"} priority={@incident.priority} />
        <span class="min-w-0 flex-1">
          <span class="block truncate font-semibold">
            {Labels.type_icon(@incident.type)} {Labels.incident_label(@incident)}
          </span>
          <span :if={@incident.address != ""} class="block truncate text-xs opacity-70">
            {@incident.address}
          </span>
        </span>
        <span class="max-w-[35%] shrink-0 truncate text-xs font-medium">
          {Enum.map_join(@incident.teams, ", ", & &1.name)}
        </span>
        <span class={[
          "shrink-0 rounded px-1.5 py-0.5 text-xs font-semibold",
          Labels.incident_status_classes(@incident.status)
        ]}>
          {Labels.incident_status(@incident.status)}
        </span>
      </button>
    </article>
    """
  end

  def incident_card(assigns) do
    assigns =
      assign(assigns,
        assignable: Enum.reject(assigns.teams, &(&1.incident_id == assigns.incident.id)),
        done?: assigns.incident.status == "done"
      )

    ~H"""
    <article
      id={@id}
      aria-label={"##{@incident.number} #{Labels.incident_label(@incident)}"}
      class={[
        "rounded-xl border border-l-[6px] border-base-300 bg-base-100 p-3 shadow-sm transition hover:shadow-md",
        if(@done?,
          do: "border-l-zinc-400 opacity-90",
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
          class="ml-auto tabular-nums opacity-70"
          title={Labels.date_time(@incident.inserted_at, @tz)}
        >
          {Labels.clock(@incident.inserted_at, @tz)}
          <%= if @done? do %>
            – {Labels.clock(@incident.closed_at, @tz)}
          <% else %>
            · {Labels.age(@incident.inserted_at, @now)}
          <% end %>
        </span>
        <button
          :if={@compact}
          type="button"
          id={"toggle-incident-#{@incident.id}"}
          phx-click="toggle_incident"
          phx-value-id={@incident.id}
          aria-expanded="true"
          aria-label={gettext("Close")}
          class="ers-tap -my-2 -mr-2 grid place-items-center rounded-lg transition hover:bg-base-200"
        >
          <.icon name="hero-chevron-up-micro" class="size-4" />
        </button>
      </div>

      <.link patch={~p"/incidents/#{@incident.id}"} class="block py-1">
        <h3 class="text-base font-semibold leading-snug hover:underline">
          {Labels.incident_label(@incident)}
        </h3>
      </.link>

      <div
        :if={@incident.address != "" || @incident.teams != []}
        class="flex flex-wrap items-center gap-x-3 gap-y-1.5"
      >
        <div :if={@incident.address != ""} class="flex min-w-0 items-center gap-1 text-sm opacity-80">
          <.icon name="hero-map-pin-micro" class="size-4 shrink-0" />
          <span class="truncate">{@incident.address}</span>
          <button
            :if={@show_map && @incident.lat}
            type="button"
            id={"locate-#{@incident.id}"}
            aria-label={gettext("Map: show #%{number}", number: @incident.number)}
            phx-click="locate"
            phx-value-id={@incident.id}
            class="ers-tap -my-2.5 shrink-0 rounded px-2 text-sm font-medium text-sky-700 hover:underline dark:text-sky-400"
          >
            {gettext("Map")}
          </button>
        </div>
        <span
          :for={team <- @incident.teams}
          class="inline-flex items-center gap-1.5 rounded-full bg-base-200 py-0.5 pr-2.5 pl-2 text-xs font-medium"
        >
          <.icon name={Labels.team_kind_icon(team.kind)} class="size-3.5 opacity-70" />
          {team.name}
          <span class="opacity-70">{Labels.team_status(team.status)}</span>
        </span>
      </div>
      <p :if={@incident.contact != ""} class="mt-0.5 flex items-center gap-1 text-xs opacity-70">
        <.icon name="hero-phone-micro" class="size-3.5 shrink-0" />{@incident.contact}
      </p>
      <p :if={@incident.description != ""} class="mt-1.5 line-clamp-2 text-sm opacity-80">
        {@incident.description}
      </p>

      <div class="mt-2 flex flex-wrap items-center gap-1.5">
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
            aria-label={gettext("Assign team to #%{number}", number: @incident.number)}
            data-instant
            class="ers-tap max-w-[16rem] min-w-0 flex-[1_1_8rem] cursor-pointer max-sm:max-w-none max-sm:basis-full rounded-lg border border-base-300 bg-base-100 px-2 text-sm font-medium transition hover:border-base-content/40"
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
            step == "done" &&
              if(@incident.teams == [],
                do: gettext("Close incident #%{number}?", number: @incident.number),
                else: gettext("Close incident? Assigned teams will be released as available.")
              )
          }
          class={[
            "ers-tap rounded-lg px-3 text-sm font-semibold transition active:scale-95",
            if(step == "done",
              do: "border border-base-300 hover:border-base-content/40 hover:bg-base-200",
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

  attr :priority, :integer, required: true

  @doc """
  The priority where only the colour of the edge shows it: as text for a screen reader,
  and a sign for what is urgent or not known, for those who cannot tell the colours apart.
  """
  def priority_mark(assigns) do
    ~H"""
    <span
      :if={@priority in [0, 1]}
      aria-hidden="true"
      title={Labels.priority(@priority)}
      class={["priority-mark shrink-0 rounded px-1.5 font-bold", Labels.priority_classes(@priority)]}
      phx-no-format
    >{if @priority == 1, do: "!", else: "?"}</span>
    <span class="sr-only">{gettext("Priority")}: {Labels.priority(@priority)}</span>
    """
  end

  ## Journal

  attr :id, :string, required: true
  attr :entry, :map, required: true
  attr :tz, :integer, required: true
  attr :today, Date, default: nil, doc: "entries of another day show their date as well"

  def journal_item(assigns) do
    assigns = assign(assigns, :day, Labels.local_date(assigns.entry.inserted_at, assigns.tz))

    ~H"""
    <li id={@id} class="flex gap-3 px-4 py-2 text-sm">
      <time
        class="shrink-0 pt-px text-right font-mono text-xs tabular-nums opacity-70"
        datetime={DateTime.to_iso8601(@entry.inserted_at)}
        title={Labels.date_time(@entry.inserted_at, @tz)}
      >
        <span :if={@today && @day != @today} class="journal-day block">
          {Calendar.strftime(@day, "%d.%m.")}
        </span>
        {Labels.clock(@entry.inserted_at, @tz)}
      </time>
      <div class="min-w-0 flex-1">
        <%= if @entry.event == "note" do %>
          <p class="font-medium whitespace-pre-line break-words" phx-no-format><.icon name="hero-chat-bubble-left-micro" class="mr-0.5 size-3.5 text-sky-600" /> {Labels.journal_text(@entry)}</p>
        <% else %>
          <p class="break-words opacity-80">{Labels.journal_text(@entry)}</p>
        <% end %>
        <p :if={@entry.author != ""} class="text-[11px] opacity-70">{@entry.author}</p>
      </div>
      <.link
        :if={@entry.incident_id && @entry.event not in ["incident_deleted"]}
        patch={~p"/incidents/#{@entry.incident_id}"}
        class="ers-tap -my-1.5 -mr-2.5 grid shrink-0 place-items-center self-start rounded-lg opacity-70 transition hover:opacity-100"
        aria-label={journal_link_label(@entry)}
      >
        <.icon name="hero-arrow-top-right-on-square-micro" class="size-4" />
      </.link>
    </li>
    """
  end

  # There are many of these links in the journal, so each one says where it leads.
  defp journal_link_label(%{params: %{"number" => number}}),
    do: "#{gettext("Open incident")} ##{number}"

  defp journal_link_label(_entry), do: gettext("Open incident")
end
