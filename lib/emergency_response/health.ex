defmodule EmergencyResponse.Health do
  @moduledoc """
  What `/health` and the operator's alerts (`EmergencyResponse.Alerts`) check: the data
  answers, and the disk it is on has room for the next backups (`MIN_FREE_DISK_MB`,
  default 500).
  """
  alias EmergencyResponse.{Boards, Repo}

  @doc "Problems as `{key, text}`, `[]` if all is well."
  def problems do
    Enum.reject([database_problem(), disk_problem()], &is_nil/1)
  end

  defp database_problem do
    answers? =
      if EmergencyResponse.internet?(),
        do: Boards.responsive?(),
        else: match?({:ok, _}, Repo.query("SELECT 1", []))

    unless answers?, do: {:database, "the database does not answer"}
  rescue
    _ -> {:database, "the database does not answer"}
  end

  defp disk_problem do
    dir = data_dir()
    minimum = Application.get_env(:emergency_response, :min_free_disk_mb, 500)

    case free_mb(dir) do
      {:ok, free} when free < minimum ->
        {:disk, "only #{free} MB free on the disk of #{dir}, at least #{minimum} MB needed"}

      _ ->
        nil
    end
  end

  @doc "Folder all data is in."
  def data_dir do
    if EmergencyResponse.internet?(),
      do: Application.get_env(:emergency_response, :boards_dir),
      else: Repo.config()[:database] |> Path.expand() |> Path.dirname()
  end

  @doc "Free space on the disk of `path` in MB, as `df` reports it."
  def free_mb(path) do
    with {output, 0} <- System.cmd("df", ["-Pk", path], stderr_to_stdout: true),
         [_header, line | _] <- String.split(output, "\n", trim: true),
         [_fs, _size, _used, available | _] <- String.split(line),
         {kb, ""} <- Integer.parse(available) do
      {:ok, div(kb, 1024)}
    else
      _ -> :error
    end
  rescue
    # No df: nothing to say about the disk.
    _ -> :error
  end
end
