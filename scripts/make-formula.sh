#!/bin/bash
# Prints the Homebrew formula for a released version of wallvid.
#
#   scripts/make-formula.sh 0.1.2 > ../homebrew-tap/Formula/wallvid.rb
#
# The tag v<version> must already be pushed to GitHub.
#
# Optional environment:
#   BOTTLE_SHA       sha256 of the Apple Silicon bottle; adds a `bottle do` block so
#                    Apple Silicon Macs download a prebuilt copy instead of building
#   BOTTLE_CELLAR    cellar value from `brew bottle` (default :any_skip_relocation)
#   BOTTLE_ROOT_URL  where bottles are downloaded from (default: the GitHub release)
#   WALLVID_TARBALL  compute the source checksum from a local .tar.gz (for testing)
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

bottle=""
if [[ -n "${BOTTLE_SHA:-}" ]]; then
  root_url="${BOTTLE_ROOT_URL:-https://github.com/${repo}/releases/download/v${version}}"
  cellar="${BOTTLE_CELLAR:-:any_skip_relocation}"
  # Built with a macOS 14 deployment target, so the Sonoma bottle also serves newer macOS.
  bottle="
  bottle do
    root_url \"${root_url}\"
    sha256 cellar: ${cellar}, arm64_sonoma: \"${BOTTLE_SHA}\"
  end
"
fi

cat <<FORMULA
class Wallvid < Formula
  desc "Turn your videos into a live desktop wallpaper"
  homepage "https://github.com/${repo}"
  url "${url}"
  sha256 "${sha}"
  license "MIT"
${bottle}
  depends_on macos: :sonoma

  def install
    ohai "Building wallvid for your Mac (about a minute)…"
    system "swift", "build", "--disable-sandbox", "-c", "release"
    bin.install ".build/release/wallvid"
  end

  def caveats
    <<~EOS

      ██╗    ██╗  █████╗  ██╗      ██╗      ██╗   ██╗ ██╗ ██████╗
      ██║    ██║ ██╔══██╗ ██║      ██║      ██║   ██║ ██║ ██╔══██╗
      ██║ █╗ ██║ ███████║ ██║      ██║      ██║   ██║ ██║ ██║  ██║
      ██║███╗██║ ██╔══██║ ██║      ██║      ╚██╗ ██╔╝ ██║ ██║  ██║
      ╚███╔███╔╝ ██║  ██║ ███████╗ ███████╗  ╚████╔╝  ██║ ██████╔╝
       ╚══╝╚══╝  ╚═╝  ╚═╝ ╚══════╝ ╚══════╝   ╚═══╝   ╚═╝ ╚═════╝
      video wallpaper for your Mac · v#{version}

      ✓ Installed! To set up your wallpaper, type:

          wallvid

      ──────────────────────────────────────────────────────────────
      Help       wallvid help
      Uninstall  wallvid login off && wallvid stop && brew uninstall wallvid
    EOS
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/wallvid --version")
  end
end
FORMULA
