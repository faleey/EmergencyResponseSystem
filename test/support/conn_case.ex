defmodule EmergencyResponseWeb.ConnCase do
  @moduledoc """
  This module defines the test case to be used by
  tests that require setting up a connection.

  Such tests rely on `Phoenix.ConnTest` and also
  import other functionality to make it easier
  to build common data structures and query the data layer.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use EmergencyResponseWeb.ConnCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      # The default endpoint for testing
      @endpoint EmergencyResponseWeb.Endpoint

      use EmergencyResponseWeb, :verified_routes

      # Import conveniences for testing with connections
      import Plug.Conn
      import Phoenix.ConnTest
      import EmergencyResponseWeb.ConnCase
    end
  end

  @doc "What an approved phone of this member sends when it connects."
  def approved_phone_token(member) do
    phone =
      EmergencyResponse.Repo.insert!(%EmergencyResponse.Operations.Phone{
        member_id: member.id,
        code: "1234",
        approved_at: DateTime.utc_now(:second)
      })

    EmergencyResponseWeb.JoinLive.sign(phone)
  end

  setup tags do
    EmergencyResponse.DataCase.setup_sandbox(tags)
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end
end
