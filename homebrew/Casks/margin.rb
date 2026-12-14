cask "margin" do
  version "0.1.0"
  sha256 "8d1c410c8f6672032a9caec3e53a949603e72b868d0460500f2be8694d883de4"

  url "https://github.com/ber-ners/Margin/releases/download/margin-v#{version}/Margin-#{version}.zip"
  name "Margin"
  desc "Native macOS calendar, workspace, and edge dock"
  homepage "https://github.com/ber-ners/Margin"

  livecheck do
    url :url
    strategy :github_latest
  end

  app "Margin.app"

  caveats do
    <<~EOS
      This build is not notarized by Apple. On first launch, open Margin.app,
      dismiss the Gatekeeper warning, then approve it in System Settings >
      Privacy & Security > Open Anyway. Removing quarantine is optional and
      must be done by you, not by this cask.
    EOS
  end
end
