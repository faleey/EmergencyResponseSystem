defmodule EmergencyResponse.FakeS3 do
  @moduledoc """
  An S3 bucket in memory, for `Req.Test`: answers the requests of
  `EmergencyResponse.Offsite` (put, get, delete, list) and refuses unsigned ones.

      store = start_supervised!(EmergencyResponse.FakeS3)
      Req.Test.stub(EmergencyResponse.Offsite, &EmergencyResponse.FakeS3.call(&1, store))
  """
  use Agent

  import Plug.Conn

  @bucket "/bucket"

  def start_link(_opts), do: Agent.start_link(fn -> %{} end)

  @doc "All objects, key => content."
  def objects(store), do: Agent.get(store, & &1)

  def put_object(store, key, data), do: Agent.update(store, &Map.put(&1, key, data))

  def call(conn, store) do
    signed? = match?(["AWS4-HMAC-SHA256 " <> _], get_req_header(conn, "authorization"))

    cond do
      not signed? -> send_resp(conn, 403, "<Error><Code>AccessDenied</Code></Error>")
      conn.request_path == @bucket -> list(conn, store)
      true -> object(conn, store, String.replace_prefix(conn.request_path, @bucket <> "/", ""))
    end
  end

  defp object(%{method: "PUT"} = conn, store, key) do
    {:ok, body, conn} = read_all(conn, "")
    put_object(store, key, body)
    send_resp(conn, 200, "")
  end

  defp object(%{method: "GET"} = conn, store, key) do
    case objects(store) do
      %{^key => data} -> send_resp(conn, 200, data)
      _ -> send_resp(conn, 404, "<Error><Code>NoSuchKey</Code></Error>")
    end
  end

  defp object(%{method: "DELETE"} = conn, store, key) do
    Agent.update(store, &Map.delete(&1, key))
    send_resp(conn, 204, "")
  end

  defp read_all(conn, acc) do
    case read_body(conn) do
      {:ok, body, conn} -> {:ok, acc <> body, conn}
      {:more, body, conn} -> read_all(conn, acc <> body)
    end
  end

  defp list(conn, store) do
    conn = fetch_query_params(conn)
    prefix = conn.query_params["prefix"] || ""
    keys = store |> objects() |> Map.keys() |> Enum.filter(&String.starts_with?(&1, prefix))

    {keys, prefixes} =
      case conn.query_params["delimiter"] do
        nil ->
          {keys, []}

        delimiter ->
          Enum.reduce(keys, {[], []}, fn key, {keys, prefixes} ->
            case String.split(String.replace_prefix(key, prefix, ""), delimiter, parts: 2) do
              [_name] -> {[key | keys], prefixes}
              [folder, _rest] -> {keys, [prefix <> folder <> delimiter | prefixes]}
            end
          end)
      end

    xml =
      "<ListBucketResult>" <>
        Enum.map_join(Enum.sort(keys), &"<Contents><Key>#{&1}</Key></Contents>") <>
        Enum.map_join(
          prefixes |> Enum.uniq() |> Enum.sort(),
          &"<CommonPrefixes><Prefix>#{&1}</Prefix></CommonPrefixes>"
        ) <>
        "<IsTruncated>false</IsTruncated></ListBucketResult>"

    conn |> put_resp_content_type("application/xml") |> send_resp(200, xml)
  end
end
