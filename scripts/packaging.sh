#!/usr/bin/env bash
# Homebrew formula and cask for a Mouser release, with real checksums. Apple Silicon only.
#
#     scripts/packaging.sh brew VERSION --assets DIR [--root ROOT]   # files from the Release workflow
#     scripts/packaging.sh brew VERSION --release [--root ROOT]      # download the published assets
#     scripts/packaging.sh check [ROOT]                              # the committed files are sound
#
# `brew` hashes the aarch64 macOS tarball (formula) and dmg (cask), checks each against its published
# `.sha256` when there is one, and writes Formula/mouser.rb and Casks/mouser.rb. It refuses (exit 1,
# nothing written) when an asset is missing, found twice with different contents, or doesn't match its
# `.sha256`, so a release never commits an empty hash. `check` fails on an empty or malformed sha256,
# a url for another version than `version`, a missing `depends_on arch: :arm64`, or an Intel block.
# Plain bash, sha256sum (or shasum) and curl. docs/release.md §Homebrew.
set -euo pipefail

REPO=https://github.com/WeirdBrains/mouser
TRIPLE=aarch64-apple-darwin
FORMULA_ASSET=mouser-$TRIPLE.tar.gz
CASK_ASSET=Mouser-$TRIPLE.dmg
VERSION_RE='^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?$'
HEX_RE='^[0-9a-f]{64}$'
HERE=$(cd "$(dirname "$0")" && pwd)

fail() { echo "packaging: $*" >&2; exit 1; }
url_for() { echo "$REPO/releases/download/v$1/$2"; }
sha_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}
# The hash in a `.sha256` file (`HASH` or `HASH  name`).
sidecar() {
  local h
  h=$(awk 'NR==1 {print tolower($1); exit}' "$1")
  [[ $h =~ $HEX_RE ]] || fail "$2.sha256 holds no sha256: '$(head -c 80 "$1")'"
  echo "$h"
}
# Hash of asset NAME under DIR, searched recursively (one folder per downloaded artifact).
from_dir() {
  local dir=$1 name=$2 got="" p h n=0
  while IFS= read -r -d '' p; do
    n=$((n + 1)); h=$(sha_of "$p")
    if [ -z "$got" ]; then got=$h
    elif [ "$h" != "$got" ]; then fail "$name is in $dir $n times with different contents"; fi
  done < <(find "$dir" -type f -name "$name" -print0 | sort -z)
  [ -n "$got" ] || fail "$name is not in $dir"
  while IFS= read -r -d '' p; do
    if [ -f "$p.sha256" ] && [ "$(sidecar "$p.sha256" "$name")" != "$got" ]; then
      fail "$name does not match its .sha256 ($p)"
    fi
  done < <(find "$dir" -type f -name "$name" -print0 | sort -z)
  echo "$got"
}
# Download the published asset and its .sha256; they must agree.
from_release() {
  local ver=$1 name=$2 tmp=$3 got
  curl -fsSL --max-time 120 -A mouser-packaging -o "$tmp/$name" "$(url_for "$ver" "$name")" \
    && curl -fsSL --max-time 120 -A mouser-packaging -o "$tmp/$name.sha256" "$(url_for "$ver" "$name").sha256" \
    || fail "could not download $name for v$ver"
  got=$(sha_of "$tmp/$name")
  [ "$(sidecar "$tmp/$name.sha256" "$name")" = "$got" ] || fail "$name: the download does not match the published .sha256"
  rm -f "$tmp/$name"
  echo "$got"
}

formula() { # VERSION SHA
  cat <<RB
class Mouser < Formula
  desc "Mouser terminal emulator"
  homepage "https://github.com/WeirdBrains/mouser"
  url "$(url_for "$1" "$FORMULA_ASSET")"
  version "$1"
  sha256 "$2"

  depends_on arch: :arm64
  depends_on :macos

  def install
    bin.install "mouser-app" => "mouser"
    (lib/"mouser").install "engines"
  end
end
RB
}
cask() { # VERSION SHA
  cat <<RB
cask "mouser" do
  version "$1"
  sha256 "$2"

  url "$(url_for "$1" "$CASK_ASSET")"
  name "Mouser"
  desc "Mouser terminal emulator"
  homepage "https://github.com/WeirdBrains/mouser"

  auto_updates false
  depends_on arch: :arm64

  app "Mouser.app"
end
RB
}

# check_file FILE KIND: print each problem (nothing: sound).
check_file() {
  local f=$1 kind=$2 ver sha url want asset n
  ver=$(sed -n 's/^[[:space:]]*version "\([^"]*\)".*/\1/p' "$f" | head -n 1)
  [[ $ver =~ $VERSION_RE ]] || { echo "$kind: no version"; return; }
  if [ "$kind" = formula ]; then asset=$FORMULA_ASSET; else asset=$CASK_ASSET; fi
  n=$(grep -c '^[[:space:]]*sha256 ' "$f" || true)
  sha=$(sed -n 's/^[[:space:]]*sha256 "\([^"]*\)".*/\1/p' "$f" | head -n 1)
  if [ "$n" != 1 ] || ! [[ $sha =~ $HEX_RE ]]; then echo "$kind: sha256 is '$sha', not one sha256"; fi
  want=$(url_for "$ver" "$asset")
  n=$(grep -c '^[[:space:]]*url ' "$f" || true)
  url=$(sed -n 's/^[[:space:]]*url "\([^"]*\)".*/\1/p' "$f" | head -n 1)
  if [ "$n" != 1 ] || [ "$url" != "$want" ]; then echo "$kind: url '$url', want $want"; fi
  grep -q '^[[:space:]]*depends_on arch: :arm64$' "$f" || echo "$kind: no depends_on arch: :arm64"
  if grep -qE 'on_intel|x86_64-apple-darwin' "$f"; then echo "$kind: has an Intel block or url (Apple Silicon only)"; fi
}
check() {
  local root=$1 problems
  problems=$(for pair in "Formula/mouser.rb formula" "Casks/mouser.rb cask"; do
    set -- $pair
    if [ -f "$root/$1" ]; then check_file "$root/$1" "$2"; else echo "$1 is missing"; fi
  done)
  [ -z "$problems" ] || fail "$problems"
  echo "Formula/mouser.rb and Casks/mouser.rb: Apple Silicon url and sha256 are sound"
}

brew() {
  local ver=${1#v} src=$2 dir=${3:-} root=$4 fsha csha tmp
  [[ $ver =~ $VERSION_RE ]] || fail "not a version: '$ver'"
  if [ "$src" = release ]; then
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    fsha=$(from_release "$ver" "$FORMULA_ASSET" "$tmp"); csha=$(from_release "$ver" "$CASK_ASSET" "$tmp")
  else
    fsha=$(from_dir "$dir" "$FORMULA_ASSET"); csha=$(from_dir "$dir" "$CASK_ASSET")
  fi
  [[ $fsha =~ $HEX_RE && $csha =~ $HEX_RE ]] || fail "not a sha256"
  local w; w=$(mktemp -d)
  formula "$ver" "$fsha" > "$w/formula.rb"; cask "$ver" "$csha" > "$w/cask.rb"
  local p; p=$( { check_file "$w/formula.rb" formula; check_file "$w/cask.rb" cask; } | paste -sd ';' -)
  [ -z "$p" ] || { rm -rf "$w"; fail "$p"; }
  mkdir -p "$root/Formula" "$root/Casks"
  mv "$w/formula.rb" "$root/Formula/mouser.rb"; mv "$w/cask.rb" "$root/Casks/mouser.rb"; rm -rf "$w"
  echo "cask arm: $csha"
  echo "formula arm: $fsha"
}

[ $# -ge 1 ] || fail "usage: packaging.sh brew VERSION (--assets DIR | --release) [--root ROOT] | check [ROOT]"
cmd=$1; shift
case $cmd in
  brew)
    [ $# -ge 1 ] || fail "brew needs a VERSION"
    ver=$1; shift; src=""; dir=""; root=$(cd "$HERE/.." && pwd)
    while [ $# -gt 0 ]; do
      case $1 in
        --assets) [ $# -ge 2 ] || fail "--assets needs a DIR"; [ -z "$src" ] || fail "--assets and --release are exclusive"; src=assets; dir=$2; shift 2 ;;
        --release) [ -z "$src" ] || fail "--assets and --release are exclusive"; src=release; shift ;;
        --root) [ $# -ge 2 ] || fail "--root needs a ROOT"; root=$2; shift 2 ;;
        *) fail "unknown argument: $1" ;;
      esac
    done
    [ -n "$src" ] || fail "brew needs --assets DIR or --release"
    brew "$ver" "$src" "$dir" "$root" ;;
  check) check "${1:-$(cd "$HERE/.." && pwd)}" ;;
  *) fail "unknown command: $cmd" ;;
esac
