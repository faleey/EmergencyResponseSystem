defmodule EmergencyResponse.GeocoderTest do
  use ExUnit.Case, async: true

  alias EmergencyResponse.Geocoder

  test "certificates that cannot be decoded are left out" do
    %{cert: der} = :public_key.pkix_test_root_cert(~c"Test", [])
    valid = {:cert, der, :public_key.pkix_decode_cert(der, :otp)}
    invalid = {:cert, "not a certificate", nil}

    assert Geocoder.readable_certificates([invalid, valid]) == [valid]
  end
end
