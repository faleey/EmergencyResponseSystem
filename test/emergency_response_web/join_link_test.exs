defmodule EmergencyResponseWeb.JoinLinkTest do
  use ExUnit.Case, async: true

  alias EmergencyResponseWeb.JoinLink

  test "replaces localhost with the network address" do
    assert JoinLink.url("http://localhost:4000/presence/1", "abc", "de", fn -> "192.168.0.5" end) ==
             "http://192.168.0.5:4000/join/abc?locale=de"
  end

  test "keeps the address the board was opened with" do
    assert JoinLink.url("https://einsatz.example.ch/presence/1", "abc", "de", fn -> nil end) ==
             "https://einsatz.example.ch/join/abc?locale=de"
  end

  test "is nil without a network" do
    assert JoinLink.url("http://localhost:4000/", "abc", "de", fn -> nil end) == nil
  end

  test "renders an inline SVG" do
    assert JoinLink.qr_svg("http://192.168.0.5:4000/join/abc") =~ ~r/\A<svg /
  end
end
