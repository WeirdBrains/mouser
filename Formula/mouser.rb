class Mouser < Formula
  desc "Mouser terminal emulator"
  homepage "https://github.com/WeirdBrains/mouser"
  url "https://github.com/WeirdBrains/mouser/releases/download/v1.7.0/mouser-aarch64-apple-darwin.tar.gz"
  version "1.7.0"
  sha256 "903c98042f69640ed88e05c0c8992dee6ec15bdd659252b1154af4a65331734f"

  depends_on arch: :arm64
  depends_on :macos

  def install
    bin.install "mouser-app" => "mouser"
    (lib/"mouser").install "engines"
  end
end
