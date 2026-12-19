defmodule EmergencyResponse.Accounts do
  @moduledoc """
  Personal logins of a board on the internet, instead of one password shared by all.

  Every person of the command post has an account with a username, a password and a
  name; what they do is written into the journal under that name. A board admin
  (role `admin`) creates the accounts, resets their passwords, and creates the device
  links of big screens and printouts. Others have the role `command_post`. A board has
  at least one active admin as soon as it has an account.

  Passwords are created by the board and shown once; there is no e-mail. A new password,
  a deactivation or a deletion logs the account's devices out, as every login carries
  the account's `session_token`.

  A laptop with one board in the command post's network uses its PIN instead.
  """
  import Ecto.Query

  import EmergencyResponse.Operations.Changes, only: [broadcast: 2, journal: 3]

  alias EmergencyResponse.Accounts.{Account, DeviceLink, Password}
  alias EmergencyResponse.Repo

  @min_password 10

  ## Accounts

  def list_accounts,
    do: Repo.all(from a in Account, order_by: [desc: a.active, asc: fragment("lower(?)", a.name)])

  def get_account(id) when is_integer(id), do: Repo.get(Account, id)
  def get_account(_), do: nil

  @doc "Whether the board has accounts; without, it still has only its board password."
  def any? do
    Repo.exists?(Account)
  end

  def change_account(%Account{} = account, attrs \\ %{}), do: Account.changeset(account, attrs)

  @doc """
  Checks the first admin of a board before the board is created: `:ok`,
  `{:error, :invalid_admin}` or `{:error, :weak_password}`.
  """
  def check_first_admin(attrs, password) do
    attrs = attrs |> stringify() |> Map.put("role", "admin")

    cond do
      not Account.changeset(%Account{}, attrs, unique: false).valid? -> {:error, :invalid_admin}
      not strong?(password) -> {:error, :weak_password}
      true -> :ok
    end
  end

  @doc "Creates an account with a new password: `{:ok, account, password}`."
  def create_account(attrs, actor) do
    password = Password.generate()

    with {:ok, account} <- insert_account(attrs, password, actor) do
      {:ok, account, password}
    end
  end

  @doc """
  The first admin of a board, with the password the person chose. Only while the board
  has no account.
  """
  def create_first_admin(attrs, password) do
    attrs = attrs |> stringify() |> Map.put("role", "admin")

    cond do
      any?() ->
        {:error, :exists}

      not strong?(password) ->
        {:error, :weak_password}

      true ->
        name = attrs["name"] |> to_string() |> String.trim()
        insert_account(attrs, password, name)
    end
  end

  defp insert_account(attrs, password, actor) do
    changeset =
      %Account{password_hash: Password.hash(password), session_token: Password.token()}
      |> Account.changeset(attrs)

    Repo.transact(fn ->
      with {:ok, account} <- Repo.insert(changeset) do
        journal("account_created", %{"name" => account.name, "role" => account.role}, actor)
        {:ok, account}
      end
    end)
    |> broadcast(actor)
  end

  @doc "Name, username and role. The last active admin stays an admin."
  def update_account(%Account{} = account, attrs, actor) do
    changeset = Account.changeset(account, attrs)

    Repo.transact(fn ->
      with :ok <- keeps_an_admin(account, Ecto.Changeset.get_field(changeset, :role), true),
           {:ok, updated} <- Repo.update(changeset) do
        journal("account_changed", %{"name" => updated.name, "role" => updated.role}, actor)
        {:ok, updated}
      end
    end)
    |> broadcast(actor)
  end

  @doc "A new password for somebody who forgot theirs: `{:ok, account, password}`."
  def reset_password(%Account{} = account, actor) do
    password = Password.generate()

    result =
      Repo.transact(fn ->
        updated =
          account
          |> Ecto.Changeset.change(
            password_hash: Password.hash(password),
            session_token: Password.token()
          )
          |> Repo.update!()

        journal("account_password_reset", %{"name" => updated.name}, actor)
        {:ok, updated}
      end)
      |> broadcast(actor)

    with {:ok, updated} <- result, do: {:ok, updated, password}
  end

  @doc """
  For the operator of the server, when a board has lost its admins' access: makes the
  login `username` an active admin with a new password, or creates it.
  """
  def recover_admin(username, actor) when is_binary(username) do
    case Repo.get_by(Account, username: String.downcase(String.trim(username))) do
      nil ->
        create_account(%{"name" => username, "username" => username, "role" => "admin"}, actor)

      account ->
        with {:ok, account, password} <- reset_password(account, actor) do
          account
          |> Ecto.Changeset.change(role: "admin", active: true)
          |> Repo.update!()
          |> then(&{:ok, &1, password})
        end
    end
  end

  @doc "Changes one's own password; the other devices of the account are logged out."
  def change_password(%Account{} = account, current, new) do
    cond do
      not Password.valid?(current, account.password_hash) -> {:error, :wrong_password}
      not strong?(new) -> {:error, :weak_password}
      true -> {:ok, set_password(account, new)}
    end
  end

  defp set_password(account, password) do
    account
    |> Ecto.Changeset.change(
      password_hash: Password.hash(password),
      session_token: Password.token()
    )
    |> Repo.update!()
  end

  @doc "Deactivates (logs out, keeps the name in the journal) or activates an account."
  def set_active(%Account{} = account, active?, actor) when is_boolean(active?) do
    Repo.transact(fn ->
      with :ok <- keeps_an_admin(account, account.role, active?) do
        changes =
          if active?, do: [active: true], else: [active: false, session_token: Password.token()]

        updated = account |> Ecto.Changeset.change(changes) |> Repo.update!()
        event = if active?, do: "account_activated", else: "account_deactivated"
        journal(event, %{"name" => updated.name}, actor)
        {:ok, updated}
      end
    end)
    |> broadcast(actor)
  end

  def delete_account(%Account{} = account, actor) do
    Repo.transact(fn ->
      with :ok <- keeps_an_admin(account, "command_post", false) do
        Repo.delete!(account)
        journal("account_deleted", %{"name" => account.name}, actor)
        {:ok, account}
      end
    end)
    |> broadcast(actor)
  end

  # The board must not lose its last active admin: nobody could manage it any more.
  defp keeps_an_admin(%Account{} = account, new_role, active?) do
    stays_admin? = new_role == "admin" and active?

    others =
      Repo.aggregate(
        from(a in Account,
          where: a.role == "admin" and a.active and a.id != ^account.id
        ),
        :count
      )

    if stays_admin? or others > 0, do: :ok, else: {:error, :last_admin}
  end

  @doc "The active account with this username and password, or `:error`."
  def authenticate(username, password) when is_binary(username) and is_binary(password) do
    username = username |> String.trim() |> String.downcase()

    case Repo.get_by(Account, username: username) do
      %Account{active: true} = account ->
        if Password.valid?(password, account.password_hash) do
          {:ok, account}
        else
          :error
        end

      _ ->
        Password.no_user_verify()
        :error
    end
  end

  def authenticate(_, _), do: :error

  @doc "Notes the time of the login (shown to the admins)."
  def touch_login(%Account{} = account) do
    account
    |> Ecto.Changeset.change(last_login_at: DateTime.utc_now(:second))
    |> Repo.update!()
  end

  def strong?(password), do: is_binary(password) and String.length(password) >= @min_password

  def min_password, do: @min_password

  ## Device links

  def list_device_links, do: Repo.all(from l in DeviceLink, order_by: [asc: l.id])

  def get_device_link(id) when is_integer(id), do: Repo.get(DeviceLink, id)
  def get_device_link(_), do: nil

  def change_device_link(attrs \\ %{}), do: DeviceLink.changeset(%DeviceLink{}, attrs)

  @doc """
  Creates a device link of the `kind` (see `DeviceLink`): `{:ok, link, token}`. The token
  is not kept, only its hash.
  """
  def create_device_link(attrs, actor, kind \\ "display") when kind in ["display", "standby"] do
    token = Password.token()

    changeset =
      DeviceLink.changeset(%DeviceLink{token_hash: Password.token_hash(token), kind: kind}, attrs)

    result =
      Repo.transact(fn ->
        with {:ok, link} <- Repo.insert(changeset) do
          journal(journal_event(link, "created"), %{"name" => link.name}, actor)
          {:ok, link}
        end
      end)
      |> broadcast(actor)

    with {:ok, link} <- result, do: {:ok, link, token}
  end

  @doc "The link of the `kind` with this token, or nil."
  def get_device_link_by_token(token, kind \\ "display")

  def get_device_link_by_token(token, kind) when is_binary(token),
    do: Repo.get_by(DeviceLink, token_hash: Password.token_hash(token), kind: kind)

  def get_device_link_by_token(_, _), do: nil

  def touch_device_link(%DeviceLink{} = link) do
    link
    |> Ecto.Changeset.change(last_used_at: DateTime.utc_now(:second))
    |> Repo.update!()
  end

  def delete_device_link(%DeviceLink{} = link, actor) do
    Repo.transact(fn ->
      Repo.delete!(link)
      journal(journal_event(link, "deleted"), %{"name" => link.name}, actor)
      {:ok, link}
    end)
    |> broadcast(actor)
  end

  defp journal_event(%DeviceLink{kind: "standby"}, what), do: "standby_key_" <> what
  defp journal_event(%DeviceLink{}, what), do: "device_link_" <> what

  defp stringify(attrs), do: Map.new(attrs, fn {key, value} -> {to_string(key), value} end)
end
