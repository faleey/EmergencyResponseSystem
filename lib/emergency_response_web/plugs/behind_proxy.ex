defmodule EmergencyResponseWeb.Plugs.BehindProxy do
  @moduledoc """
  On the internet the board runs behind a proxy that handles HTTPS. Takes over the
  visitor's address and the scheme from it (the latter makes cookies `secure`) and
  tells browsers to use HTTPS only.

  In the command post's network there is no proxy: the headers are ignored there, as
  anybody could send them.
  """
  import Plug.Conn

  @rewrite_on Plug.RewriteOn.init([:x_forwarded_for, :x_forwarded_proto])

  def init(opts), do: opts

  def call(conn, _opts) do
    # This process may just have answered somebody from another fire brigade.
    EmergencyResponse.Boards.leave()

    if EmergencyResponse.internet?() do
      conn
      |> Plug.RewriteOn.call(@rewrite_on)
      |> put_resp_header("strict-transport-security", "max-age=31536000")
    else
      conn
    end
  end
end
