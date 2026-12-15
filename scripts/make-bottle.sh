#!/bin/bash
# Builds the Apple Silicon "bottle" (a prebuilt wallvid Homebrew can unpack in seconds)
# for a released version, checks that it installs, and writes the final formula.
#
#   scripts/make-bottle.sh 0.1.2
#
# Needs: the tag v<version> pushed to GitHub, an Apple Silicon Mac, and no wallvid
# installed through Homebrew while it runs (`brew uninstall wallvid` first).
#
# Produces, in dist/:
#   wallvid-<version>.arm64_sonoma.bottle.tar.gz   upload this to the GitHub release v<version>
#   wallvid.rb                                      copy this to homebrew-tap/Formula/wallvid.rb
set -euo pipefail

version="${1:?usage: make-bottle.sh <version>}"
root="$(cd "$(dirname "$0")/.." && pwd)"
dist="$root/dist"
bottle="wallvid-${version}.arm64_sonoma.bottle.tar.gz"

export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_ENV_HINTS=1

[[ "$(uname -m)" == "arm64" ]] || { echo "Run this on an Apple Silicon Mac."; exit 1; }

# The tagged code must report the version being released.
tagged=$(git -C "$root" show "v${version}:Sources/wallvid/main.swift" 2>/dev/null | sed -n 's/^let version = "\(.*\)"/\1/p')
if [[ -z "$tagged" ]]; then
  echo "No tag v${version} found. Commit, then: git tag v${version} && git push origin v${version}"
  exit 1
fi
if [[ "$tagged" != "$version" ]]; then
  echo "Tag v${version} contains code that says version ${tagged}."
  echo "Set 'let version = \"${version}\"' in Sources/wallvid/main.swift, commit, move the tag, and run this again."
  exit 1
fi
if brew list --formula wallvid >/dev/null 2>&1; then
  echo "wallvid is installed through Homebrew. Run 'brew uninstall wallvid' first, then try again."
  exit 1
fi

# A throwaway local tap, removed again on exit.
tap="local/wallvid-bottle"
tapdir="$(brew --repository)/Library/Taps/local/homebrew-wallvid-bottle"
cleanup() {
  brew uninstall --force "$tap/wallvid" >/dev/null 2>&1 || true
  brew untap "$tap" >/dev/null 2>&1 || true
}
trap cleanup EXIT
cleanup
brew tap-new --no-git "$tap" >/dev/null
brew trust "$tap" >/dev/null 2>&1 || true # it's our own throwaway tap; skip Homebrew's trust prompt
mkdir -p "$tapdir/Formula" "$dist"
rm -f "$dist"/wallvid-*.bottle.tar.gz "$dist"/wallvid--*.bottle.* "$dist/wallvid.rb"

echo "==> 1/4 Building wallvid $version for the bottle (about a minute)"
"$root/scripts/make-formula.sh" "$version" > "$tapdir/Formula/wallvid.rb"
brew install --quiet --build-bottle "$tap/wallvid"

echo "==> 2/4 Packing the bottle"
cd "$dist"
brew bottle --json --no-rebuild --root-url="file://$dist" "$tap/wallvid" >/dev/null
mv wallvid--"${version}".*.bottle.tar.gz "$bottle"
cellar=$(grep -o '"cellar": *"[^"]*"' wallvid--*.bottle.json | head -1 | sed 's/.*: *"\(.*\)"/\1/')
[[ "$cellar" == :* || "$cellar" == /* ]] || cellar=":any_skip_relocation"
[[ "$cellar" == /* ]] && cellar="\"$cellar\""
rm -f wallvid--*.bottle.json
sha=$(shasum -a 256 "$bottle" | cut -d' ' -f1)

echo "==> 3/4 Checking the bottle installs and runs"
brew uninstall --force "$tap/wallvid" >/dev/null
BOTTLE_SHA="$sha" BOTTLE_CELLAR="$cellar" BOTTLE_ROOT_URL="file://$dist" \
  "$root/scripts/make-formula.sh" "$version" > "$tapdir/Formula/wallvid.rb"
brew install --quiet --force-bottle "$tap/wallvid" >/dev/null
installed=$("$(brew --prefix)/opt/wallvid/bin/wallvid" --version)
[[ "$installed" == "$version" ]] || { echo "Bottle check failed: got version '$installed'"; exit 1; }
echo "    ok: the bottle installs and reports version $installed"

echo "==> 4/4 Writing the formula"
BOTTLE_SHA="$sha" BOTTLE_CELLAR="$cellar" "$root/scripts/make-formula.sh" "$version" > "$dist/wallvid.rb"

cat <<DONE

Done. Next:
  1. Open https://github.com/Amith-Abey-Stephen/wallvid/releases/tag/v${version}
     (click "Create release from tag" if there's no release yet), drag in
       $dist/$bottle
     and publish.
  2. Copy the formula into the tap and push it:
       cp "$dist/wallvid.rb" ../homebrew-tap/Formula/wallvid.rb
       cd ../homebrew-tap && git commit -am "wallvid ${version}" && git push
DONE
