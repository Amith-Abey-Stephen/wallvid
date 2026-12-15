#!/bin/bash
# Prints the Homebrew formula for a released version of wallvid.
#
#   scripts/make-formula.sh 0.1.0 > ../homebrew-tap/Formula/wallvid.rb
#
# The tag v<version> must already be pushed to GitHub. Set WALLVID_TARBALL to a
# local .tar.gz to compute the checksum from a file instead (for testing).
set -euo pipefail

version="${1:?usage: make-formula.sh <version>}"
repo="Amith-Abey-Stephen/wallvid"
url="https://github.com/${repo}/archive/refs/tags/v${version}.tar.gz"

if [[ -n "${WALLVID_TARBALL:-}" ]]; then
  sha=$(shasum -a 256 "$WALLVID_TARBALL" | cut -d' ' -f1)
  url="file://${WALLVID_TARBALL}"
else
  sha=$(curl -fsSL "$url" | shasum -a 256 | cut -d' ' -f1)
fi

cat <<FORMULA
class Wallvid < Formula
  desc "Play a folder of videos as your macOS desktop wallpaper"
  homepage "https://github.com/${repo}"
  url "${url}"
  sha256 "${sha}"
  license "MIT"

  depends_on macos: :sonoma

  def install
    system "swift", "build", "--disable-sandbox", "-c", "release"
    bin.install ".build/release/wallvid"
  end

  def caveats
    <<~EOS
      Run \`wallvid\` to set up your wallpaper (or \`wallvid help\` for all commands).

      Before uninstalling, turn off launch at login and stop it:
        wallvid login off && wallvid stop
    EOS
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/wallvid --version")
  end
end
FORMULA
