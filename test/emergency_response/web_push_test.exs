defmodule EmergencyResponse.WebPushTest do
  use ExUnit.Case, async: true

  alias EmergencyResponse.Push.WebPush

  defp decode(text), do: Base.url_decode64!(text, padding: false)

  test "encrypts as the example of RFC 8291 does" do
    phone_public =
      decode(
        "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4"
      )

    key = {
      decode(
        "BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8"
      ),
      decode("yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw")
    }

    body =
      WebPush.encrypt(
        "When I grow up, I want to be a watermelon",
        phone_public,
        decode("BTBZMqHH6r4Tts7J_aSIgg"),
        salt: decode("DGv6ra1nlYgDCS1FRnbzlw"),
        key: key
      )

    assert Base.url_encode64(body, padding: false) ==
             "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN"
  end

  test "every message is encrypted differently" do
    {phone_public, _} = :crypto.generate_key(:ecdh, :prime256v1)
    auth = :crypto.strong_rand_bytes(16)

    assert WebPush.encrypt("x", phone_public, auth) != WebPush.encrypt("x", phone_public, auth)
  end

  test "the server proves itself to the push service with a token signed by its key" do
    now = System.os_time(:second)

    "vapid t=" <> rest =
      WebPush.authorization("https://fcm.googleapis.com/fcm/send/abc", now)

    [token, "k=" <> key] = String.split(rest, ", ")
    [header, claims, signature] = String.split(token, ".")

    assert decode(key) == WebPush.public_key()
    assert byte_size(WebPush.public_key()) == 65
    assert Jason.decode!(decode(header)) == %{"typ" => "JWT", "alg" => "ES256"}

    assert Jason.decode!(decode(claims)) == %{
             "aud" => "https://fcm.googleapis.com",
             "exp" => now + 12 * 3600,
             "sub" => EmergencyResponseWeb.Endpoint.url()
           }

    <<r::256, s::256>> = decode(signature)
    der = :public_key.der_encode(:"ECDSA-Sig-Value", {:"ECDSA-Sig-Value", r, s})

    assert :crypto.verify(:ecdsa, :sha256, header <> "." <> claims, der, [
             WebPush.public_key(),
             :prime256v1
           ])
  end

  test "the request tells the push service how long to keep the message" do
    {phone_public, _} = :crypto.generate_key(:ecdh, :prime256v1)

    {headers, body} =
      WebPush.request(
        "https://web.push.apple.com/abc",
        phone_public,
        :crypto.strong_rand_bytes(16),
        "text",
        topic: "job"
      )

    headers = Map.new(headers)
    assert headers["content-encoding"] == "aes128gcm"
    assert headers["ttl"] == "1800"
    assert headers["topic"] == "job"
    assert headers["authorization"] =~ "vapid t="
    # Salt, record size, key and its length, the text with its end mark, and the tag.
    assert byte_size(body) == 16 + 4 + 1 + 65 + 5 + 16
  end
end
