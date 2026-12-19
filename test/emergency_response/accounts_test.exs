defmodule EmergencyResponse.AccountsTest do
  use EmergencyResponse.DataCase, async: false

  alias EmergencyResponse.Accounts
  alias EmergencyResponse.Accounts.{Account, Password}

  @password "sicheres passwort"

  defp admin! do
    {:ok, admin} =
      Accounts.create_first_admin(%{"name" => "Muster Anna", "username" => "anna"}, @password)

    admin
  end

  defp account!(username, role \\ "command_post") do
    {:ok, account, password} =
      Accounts.create_account(
        %{"name" => "Muster #{username}", "username" => username, "role" => role},
        "Anna"
      )

    {account, password}
  end

  test "passwords are hashed with a salt and checked" do
    hash = Password.hash("geheim")
    assert hash =~ ~r/\Apbkdf2-sha256\$\d+\$/
    refute hash == Password.hash("geheim")
    assert Password.valid?("geheim", hash)
    refute Password.valid?("Geheim", hash)
    refute Password.valid?("geheim", "kaputt")
    assert Password.generate() =~ ~r/\A[a-z2-9]{4}-[a-z2-9]{4}-[a-z2-9]{4}\z/
  end

  test "the first admin chooses a password, once" do
    assert {:error, :weak_password} =
             Accounts.create_first_admin(%{"name" => "A", "username" => "a1"}, "kurz")

    refute Accounts.any?()
    admin = admin!()
    assert admin.role == "admin"

    assert {:error, :exists} =
             Accounts.create_first_admin(%{"name" => "B", "username" => "b1"}, @password)
  end

  test "a new login gets a generated password and is in the journal" do
    admin!()
    {account, password} = account!("beat")
    assert {:ok, %Account{id: id}} = Accounts.authenticate(" BEAT ", password)
    assert id == account.id
    assert :error = Accounts.authenticate("beat", "falsch")
    assert :error = Accounts.authenticate("niemand", password)
    assert Enum.any?(EmergencyResponse.Operations.all_journal(), &(&1.event == "account_created"))
  end

  test "usernames are unique and simple" do
    admin!()
    account!("beat")

    for username <- ["beat", "Beat Muster", "ä", "x"] do
      assert {:error, %Ecto.Changeset{}} =
               Accounts.create_account(
                 %{"name" => "X", "username" => username, "role" => "command_post"},
                 "t"
               )
    end
  end

  test "a new password or a deactivation ends the logins of the account" do
    admin!()
    {account, old} = account!("beat")

    {:ok, reset, new} = Accounts.reset_password(account, "Anna")
    refute reset.session_token == account.session_token
    assert :error = Accounts.authenticate("beat", old)
    assert {:ok, _} = Accounts.authenticate("beat", new)

    {:ok, inactive} = Accounts.set_active(reset, false, "Anna")
    refute inactive.session_token == reset.session_token
    assert :error = Accounts.authenticate("beat", new)
  end

  test "one's own password needs the current one" do
    admin = admin!()

    assert {:error, :wrong_password} =
             Accounts.change_password(admin, "falsch", "ganz neues passwort")

    assert {:error, :weak_password} = Accounts.change_password(admin, @password, "kurz")
    assert {:ok, changed} = Accounts.change_password(admin, @password, "ganz neues passwort")
    refute changed.session_token == admin.session_token
    assert {:ok, _} = Accounts.authenticate("anna", "ganz neues passwort")
  end

  test "the board keeps an active admin" do
    admin = admin!()
    {other, _} = account!("beat")

    assert {:error, :last_admin} =
             Accounts.update_account(admin, %{"role" => "command_post"}, "t")

    assert {:error, :last_admin} = Accounts.set_active(admin, false, "t")
    assert {:error, :last_admin} = Accounts.delete_account(admin, "t")

    {:ok, _} = Accounts.update_account(other, %{"role" => "admin"}, "t")
    assert {:ok, _} = Accounts.set_active(admin, false, "t")
  end

  test "a device link is found by its token, which is not stored" do
    {:ok, link, token} = Accounts.create_device_link(%{"name" => "Grossbildschirm"}, "Anna")
    refute link.token_hash == token
    assert Accounts.get_device_link_by_token(token).id == link.id
    assert Accounts.get_device_link_by_token("falsch") == nil

    {:ok, _} = Accounts.delete_device_link(link, "Anna")
    assert Accounts.get_device_link_by_token(token) == nil
  end
end
