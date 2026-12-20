defmodule EmergencyResponse.Push.WebPush do
  @moduledoc """
  What a push service asks of a message, with OTP's crypto and no further dependency:
  the content encrypted for the phone (RFC 8291, `aes128gcm` of RFC 8188), so that the
  push service cannot read it, and the proof that it comes from this server (VAPID,
  RFC 8292).

  The server's key for that proof is derived from the endpoint's `secret_key_base`. It
  therefore survives a restart and comes back with the data on a new server, without a
  file of its own. With another secret, the phones subscribe again when their page opens.
  """
  alias EmergencyResponseWeb.Endpoint

  @curve :prime256v1
  # A message is one record of at most this size, which every push service accepts.
  @record_size 4096
  @max_payload @record_size - 16 - 1 - 86

  @doc "The largest content, in bytes, that fits into a message."
  def max_payload, do: @max_payload

  @doc "The server's public key, which the browser subscribes with (65 bytes)."
  def public_key, do: elem(server_key(), 0)

  @doc """
  Headers and body of the request that sends `payload` to a phone with the keys
  `p256dh` and `auth`, at `endpoint`. The push service keeps it for `:ttl` seconds
  while the phone cannot be reached; a newer message with the same `:topic` replaces it.
  """
  def request(endpoint, p256dh, auth, payload, opts \\ []) do
    headers =
      [
        {"content-encoding", "aes128gcm"},
        {"content-type", "application/octet-stream"},
        {"ttl", Integer.to_string(Keyword.get(opts, :ttl, 1800))},
        {"urgency", "high"},
        {"authorization", authorization(endpoint)}
      ] ++ if(opts[:topic], do: [{"topic", opts[:topic]}], else: [])

    {headers, encrypt(payload, p256dh, auth)}
  end

  @doc """
  Encrypts `payload` for the phone. `:salt` and `:key` (`{public, private}`) are random
  unless given, which only the test with the RFC's example does.
  """
  def encrypt(payload, p256dh, auth, opts \\ [])
      when byte_size(payload) <= @max_payload and byte_size(p256dh) == 65 and
             byte_size(auth) == 16 do
    salt = Keyword.get_lazy(opts, :salt, fn -> :crypto.strong_rand_bytes(16) end)

    {public, private} =
      Keyword.get_lazy(opts, :key, fn -> :crypto.generate_key(:ecdh, @curve) end)

    shared = :crypto.compute_key(:ecdh, p256dh, private, @curve)
    key = hkdf(auth, shared, "WebPush: info\0" <> p256dh <> public, 32)
    content_key = hkdf(salt, key, "Content-Encoding: aes128gcm\0", 16)
    nonce = hkdf(salt, key, "Content-Encoding: nonce\0", 12)

    # 2 marks the last (here: only) record.
    {encrypted, tag} =
      :crypto.crypto_one_time_aead(:aes_128_gcm, content_key, nonce, payload <> <<2>>, "", true)

    <<salt::binary, @record_size::32, byte_size(public), public::binary, encrypted::binary,
      tag::binary>>
  end

  @doc """
  The `Authorization` header: a token signed with the server's key, valid for the push
  service of `endpoint` for twelve hours.
  """
  def authorization(endpoint, now \\ System.os_time(:second)) do
    {public, private} = server_key()
    %URI{scheme: scheme, host: host} = URI.parse(endpoint)

    claims = %{"aud" => "#{scheme}://#{host}", "exp" => now + 12 * 3600, "sub" => Endpoint.url()}

    input =
      b64(Jason.encode!(%{"typ" => "JWT", "alg" => "ES256"})) <> "." <> b64(Jason.encode!(claims))

    {:"ECDSA-Sig-Value", r, s} =
      :public_key.der_decode(
        :"ECDSA-Sig-Value",
        :crypto.sign(:ecdsa, :sha256, input, [private, @curve])
      )

    "vapid t=#{input}.#{b64(<<r::256, s::256>>)}, k=#{b64(public)}"
  end

  # One step of HKDF with SHA-256 is enough for up to 32 bytes.
  defp hkdf(salt, input, info, length) do
    key = :crypto.mac(:hmac, :sha256, salt, input)
    binary_part(:crypto.mac(:hmac, :sha256, key, info <> <<1>>), 0, length)
  end

  # Derived once per secret and then kept: it never changes while the server runs.
  defp server_key do
    secret = Endpoint.config(:secret_key_base)

    case :persistent_term.get({__MODULE__, secret}, nil) do
      nil ->
        key = derive_key(secret, 0)
        :persistent_term.put({__MODULE__, secret}, key)
        key

      key ->
        key
    end
  end

  # Almost every 32 bytes are a key of the curve; for the others, the next ones.
  defp derive_key(secret, attempt) do
    private = Plug.Crypto.KeyGenerator.generate(secret, "web push vapid #{attempt}", length: 32)
    :crypto.generate_key(:ecdh, @curve, private)
  rescue
    ErlangError -> derive_key(secret, attempt + 1)
  end

  defp b64(binary), do: Base.url_encode64(binary, padding: false)
end
