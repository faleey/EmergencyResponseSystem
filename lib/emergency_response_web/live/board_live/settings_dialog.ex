defmodule EmergencyResponseWeb.BoardLive.SettingsDialog do
  @moduledoc """
  Settings dialog, with the lists of firehouses and incident types (each opens its own
  dialog, see `StationDialog` and `TypeDialog`), and the end of an event.
  """
  use EmergencyResponseWeb, :html

  import Phoenix.LiveView
  import EmergencyResponseWeb.BoardComponents

  alias EmergencyResponse.{OfflineMap, Operations, Standby}
  alias EmergencyResponse.Operations.Settings
  alias EmergencyResponseWeb.{Labels, MapConfig}

  @offline_radii [2, 5, 10, 20]
  @offline_zooms 14..18

  ## Opening

  def open(socket, :settings, _params) do
    settings = Operations.get_settings()

    assign(socket,
      page_title: gettext("Settings"),
      editing: settings,
      form: to_form(Operations.change_settings(settings)),
      standby: standby(),
      offline_map: offline_map(),
      offline_plan: offline_plan(settings, 5, 17)
    )
  end

  @doc "The state of the map kept for the time without internet; nil where there is none."
  def offline_map, do: if(OfflineMap.enabled?(), do: OfflineMap.status())

  # What a download of the saved map settings would fetch.
  defp offline_plan(%Settings{} = settings, radius, zoom) do
    urls = settings |> MapConfig.tile_urls() |> Enum.reject(&is_nil/1)
    tiles = OfflineMap.plan(settings.map_lat, settings.map_lon, radius, zoom).count * length(urls)

    %{
      radius: radius,
      zoom: zoom,
      tiles: tiles,
      # Roughly, for a mix of map and aerial photo tiles.
      megabytes: ceil(tiles * 25 / 1024),
      allowed?: Enum.all?(urls, &OfflineMap.allowed?/1),
      too_many?: tiles > OfflineMap.max_tiles()
    }
  end

  defp offline_choice(%{"radius" => radius, "zoom" => zoom}) do
    with {radius, ""} when radius in @offline_radii <- Integer.parse(radius),
         {zoom, ""} <- Integer.parse(zoom),
         true <- zoom in @offline_zooms do
      {radius, zoom}
    else
      _ -> {5, 17}
    end
  end

  defp offline_choice(_), do: {5, 17}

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

  def handle_event("offline_map_plan", %{"offline" => params}, socket) do
    {radius, zoom} = offline_choice(params)

    {:noreply,
     assign(socket, offline_plan: offline_plan(Operations.get_settings(), radius, zoom))}
  end

  def handle_event("offline_map_download", %{"offline" => params}, socket) do
    {radius, zoom} = offline_choice(params)
    settings = Operations.get_settings()
    urls = MapConfig.tile_urls(settings)

    socket =
      case OfflineMap.download(urls, settings.map_lat, settings.map_lon, radius, zoom) do
        :ok ->
          put_flash(
            socket,
            :info,
            gettext("The map is being downloaded. The board can be used meanwhile.")
          )

        {:error, :running} ->
          put_flash(socket, :error, gettext("A download is already running."))

        {:error, :too_many} ->
          put_flash(socket, :error, gettext("Too large: choose a smaller area or less detail."))

        {:error, _} ->
          put_flash(socket, :error, gettext("This map may not be downloaded."))
      end

    {:noreply, assign(socket, offline_map: offline_map())}
  end

  def handle_event("offline_map_cancel", _params, socket) do
    :ok = OfflineMap.cancel()
    {:noreply, assign(socket, offline_map: offline_map())}
  end

  def handle_event("offline_map_delete", _params, socket) do
    :ok = OfflineMap.delete()
    {:noreply, assign(socket, offline_map: offline_map())}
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

  defp offline_radii, do: @offline_radii
  defp offline_zooms, do: Enum.to_list(@offline_zooms)

  defp megabytes(bytes), do: ceil(bytes / 1_048_576)

  defp offline_error(:unreachable),
    do:
      gettext("The download stopped: the map service cannot be reached. Start it again to go on.")

  defp offline_error(_),
    do: gettext("The download stopped unexpectedly. Start it again to go on.")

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
  attr :offline_map, :map, default: nil
  attr :offline_plan, :map, default: nil
  attr :locale, :string, required: true

  def settings_modal(assigns)
end
