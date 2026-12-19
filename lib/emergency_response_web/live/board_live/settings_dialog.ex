defmodule EmergencyResponseWeb.BoardLive.SettingsDialog do
  @moduledoc """
  Settings dialog, with the lists of firehouses and incident types (each opens its own
  dialog, see `StationDialog` and `TypeDialog`), and the end of an event.
  """
  use EmergencyResponseWeb, :html

  import Phoenix.LiveView
  import EmergencyResponseWeb.BoardComponents

  alias EmergencyResponse.{Operations, Standby}
  alias EmergencyResponse.Operations.Settings
  alias EmergencyResponseWeb.Labels

  ## Opening

  def open(socket, :settings, _params) do
    settings = Operations.get_settings()

    assign(socket,
      page_title: gettext("Settings"),
      editing: settings,
      form: to_form(Operations.change_settings(settings)),
      standby: standby()
    )
  end

  defp standby_error(:other_version) do
    gettext(
      "The server runs another version than this laptop: update the laptop, or switch over with a downloaded copy."
    )
  end

  defp standby_error(reason), do: reason

  # On a laptop that keeps the server's copy, its state (from memory, not the database).
  defp standby, do: if(Standby.enabled?(), do: Standby.status())

  def refresh(socket), do: socket

  ## Events

  def handle_event("validate_settings", %{"settings" => params}, socket) do
    changeset =
      socket.assigns.editing
      |> Operations.change_settings(params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, form: to_form(changeset))}
  end

  def handle_event("save_settings", %{"settings" => params}, socket) do
    case Operations.update_settings(socket.assigns.editing, params, socket.assigns.actor) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Settings saved"))
         |> push_patch(to: ~p"/")}

      {:error, changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  def handle_event("use_map_view", _params, socket) do
    case socket.assigns.map_view do
      nil ->
        {:noreply, put_flash(socket, :error, gettext("Move the map first, then try again."))}

      %{lat: lat, lon: lon, zoom: zoom} ->
        params =
          Map.merge(socket.assigns.form.params || %{}, %{
            "map_lat" => lat,
            "map_lon" => lon,
            "map_zoom" => zoom
          })

        changeset = Operations.change_settings(socket.assigns.editing, params)
        {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  def handle_event("reset_event", _params, socket) do
    case Operations.reset_event(socket.assigns.actor) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Board reset. Teams were kept."))
         |> push_patch(to: ~p"/")}

      {:error, {:archive, reason}} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Nothing was deleted because the archive could not be written: %{reason}",
             reason: reason
           )
         )}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not save."))}
    end
  end

  def handle_event("fetch_standby", _params, socket) do
    socket =
      case Standby.fetch_now() do
        :ok -> put_flash(socket, :info, gettext("The server's copy is up to date."))
        {:error, reason} -> put_flash(socket, :error, standby_error(reason))
      end

    {:noreply, assign(socket, standby: standby())}
  end

  def handle_event("take_over_standby", _params, socket) do
    case Standby.take_over(socket.assigns.actor) do
      {:ok, fetched} ->
        time = if fetched, do: Calendar.strftime(fetched, "%H:%M"), else: "?"

        {:noreply,
         socket
         |> put_flash(
           :info,
           gettext(
             "The laptop now has the server's state of %{time}. Add what happened since from the printout.",
             time: time
           )
         )
         |> push_navigate(to: ~p"/")}

      {:error, :no_copy} ->
        {:noreply, put_flash(socket, :error, gettext("There is no copy from the server yet."))}

      {:error, :other_version} ->
        {:noreply, put_flash(socket, :error, standby_error(:other_version))}

      {:error, {:archive, reason}} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Nothing was replaced because the archive could not be written: %{reason}",
             reason: reason
           )
         )}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not save."))}
    end
  end

  ## Helpers

  defp settings_bases do
    for base <- Settings.map_bases() do
      label =
        case base do
          "swisstopo_color" -> gettext("swisstopo national map (colour)")
          "swisstopo_grey" -> gettext("swisstopo national map (grey)")
          "swissimage" -> gettext("SWISSIMAGE aerial photo")
          "osm" -> "OpenStreetMap"
          "custom" -> gettext("Custom tile URL")
        end

      {label, base}
    end
  end

  defp settings_geocoders do
    [
      {gettext("geo.admin.ch (Switzerland)"), "geoadmin"},
      {"Nominatim / OpenStreetMap", "nominatim"},
      {gettext("Off"), "none"}
    ]
  end

  ## Template

  # The markup is in settings_dialog/*.html.heex.
  embed_templates "settings_dialog/*"

  attr :form, :any, required: true
  attr :incident_types, :list, required: true
  attr :tz_offset, :integer, required: true
  attr :stations, :list, required: true

  attr :backup, :map, required: true
  attr :backup_dir, :string, required: true
  attr :offsite, :boolean, default: false
  attr :standby, :map, default: nil
  attr :locale, :string, required: true

  def settings_modal(assigns)
end
