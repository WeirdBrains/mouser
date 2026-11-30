cask "mouser" do
  version "1.7.0"
  sha256 "4ab5e73d1638f1bac424b8bfe6838ab2628103c0e0d3f8534974a0c83dcbd2bb"

  url "https://github.com/WeirdBrains/mouser/releases/download/v1.7.0/Mouser-aarch64-apple-darwin.dmg"
  name "Mouser"
  desc "Mouser terminal emulator"
  homepage "https://github.com/WeirdBrains/mouser"

  auto_updates false
  depends_on arch: :arm64

  app "Mouser.app"
end
