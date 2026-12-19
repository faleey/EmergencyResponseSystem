defmodule EmergencyResponse.Accounts.Password do
  @moduledoc """
  Hashes of passwords (PBKDF2-HMAC-SHA256 from OTP's crypto, no further dependency), and
  new random passwords like `abcd-efgh-jkmn`.

  Stored as `pbkdf2-sha256$<iterations>$<salt>$<hash>`, so the number of iterations can
  be raised later. Tests use fewer (`:password_iterations`).
  """

  # Without characters that are easily confused: 0/o, 1/l/i.
  @alphabet ~c"abcdefghjkmnpqrstuvwxyz23456789"

  def hash(password) when is_binary(password) do
    iterations = iterations()
    salt = :crypto.strong_rand_bytes(16)

    Enum.join(
      ["pbkdf2-sha256", iterations, b64(salt), b64(derive(password, salt, iterations))],
      "$"
    )
  end

  def valid?(password, stored) when is_binary(password) and is_binary(stored) do
    with ["pbkdf2-sha256", iterations, salt, expected] <- String.split(stored, "$"),
         {iterations, ""} <- Integer.parse(iterations),
         {:ok, salt} <- Base.url_decode64(salt, padding: false),
         {:ok, expected} <- Base.url_decode64(expected, padding: false) do
      Plug.Crypto.secure_compare(derive(password, salt, iterations), expected)
    else
      _ -> false
    end
  end

  def valid?(_, _), do: false

  @doc "Takes as long as checking a password, for logins with an unknown username."
  def no_user_verify do
    _ = derive("", "unknown user salt", iterations())
    false
  end

  @doc "A new random password: three groups of four characters, about 59 bits."
  def generate do
    Enum.map_join(1..3, "-", fn _ -> for _ <- 1..4, into: "", do: <<random_character()>> end)
  end

  @doc "A random token for links and sessions."
  def token, do: 24 |> :crypto.strong_rand_bytes() |> b64()

  @doc "How a token is kept: only its hash, so a copy of the database does not open the board."
  def token_hash(token), do: :sha256 |> :crypto.hash(token) |> b64()

  # Values beyond a multiple of the alphabet's size are dropped, so every character is
  # equally likely.
  defp random_character do
    case :crypto.strong_rand_bytes(1) do
      <<n>> when n < 248 -> Enum.at(@alphabet, rem(n, 31))
      _ -> random_character()
    end
  end

  defp derive(password, salt, iterations),
    do: :crypto.pbkdf2_hmac(:sha256, password, salt, iterations, 32)

  defp iterations, do: Application.get_env(:emergency_response, :password_iterations, 600_000)

  defp b64(binary), do: Base.url_encode64(binary, padding: false)
end
