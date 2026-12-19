defmodule EmergencyResponse.Accounts.Account do
  @moduledoc """
  A person's login to a board on the internet. `name` is written into the journal for
  everything they do. A board admin also manages the accounts and device links.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @roles ~w(admin command_post)

  schema "accounts" do
    field :username, :string
    field :name, :string
    field :role, :string, default: "command_post"
    field :password_hash, :string, redact: true
    field :session_token, :string, redact: true
    field :active, :boolean, default: true
    field :last_login_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  def roles, do: @roles

  def admin?(%__MODULE__{role: role}), do: role == "admin"

  @doc """
  Name, username and role, as set by a board admin. `unique: false` leaves out the check
  in the database, for the first admin of a board that does not exist yet.
  """
  def changeset(account, attrs, opts \\ []) do
    account
    |> cast(attrs, [:name, :username, :role])
    |> update_change(:name, &String.trim/1)
    |> update_change(:username, &(&1 |> String.trim() |> String.downcase()))
    |> validate_required([:name, :username, :role])
    |> validate_length(:name, max: 80)
    |> validate_length(:username, min: 2, max: 40)
    |> validate_format(:username, ~r/\A[a-z0-9._-]+\z/,
      message: "only letters a–z, digits, dot, dash and underscore"
    )
    |> validate_inclusion(:role, @roles)
    |> then(fn changeset ->
      if Keyword.get(opts, :unique, true),
        do: unsafe_validate_unique(changeset, :username, EmergencyResponse.Repo),
        else: changeset
    end)
    |> unique_constraint(:username)
  end
end
