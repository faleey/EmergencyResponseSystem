defmodule EmergencyResponse.Operations.IncidentTypes do
  @moduledoc """
  Lookup of the incident types. Their names are needed for every incident and
  journal line shown, so the few rows are kept in memory. `refresh/0` has to be
  called after a change is committed. Tests switch the cache off.
  """
  import Ecto.Query

  alias EmergencyResponse.Operations.IncidentType
  alias EmergencyResponse.Repo

  @doc "All types including hidden ones, in display order."
  def all do
    if cache?(), do: :persistent_term.get(__MODULE__, nil) || refresh(), else: load()
  end

  def get(key), do: Enum.find(all(), &(&1.key == key))

  def refresh do
    types = load()
    if cache?(), do: :persistent_term.put(__MODULE__, types)
    types
  end

  defp load, do: Repo.all(from t in IncidentType, order_by: [t.position, t.id])

  defp cache?, do: Application.get_env(:emergency_response, :cache_incident_types, true)
end
