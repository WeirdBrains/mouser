#!/usr/bin/env bash
# Tests for scripts/packaging.sh: the Homebrew formula and cask get a real Apple Silicon sha256 and
# url, and a missing, changed or doubled asset writes nothing.   bash scripts/test-packaging.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PK=$HERE/packaging.sh
NAMES=(mouser-aarch64-apple-darwin.tar.gz Mouser-aarch64-apple-darwin.dmg)
pass=0; failed=0
ok() { pass=$((pass + 1)); echo "ok - $1"; }
no() { failed=$((failed + 1)); echo "FAIL - $1"; }
sha() { if command -v sha256sum >/dev/null 2>&1; then printf '%s' "$1" | sha256sum | cut -d' ' -f1; else printf '%s' "$1" | shasum -a 256 | cut -d' ' -f1; fi; }
setup() {
  T=$(mktemp -d); ROOT=$T/repo; DIST=$T/dist; mkdir -p "$ROOT"
  # As actions/download-artifact lays them out: one folder per artifact.
  for n in "${NAMES[@]}"; do
    d=$DIST/${n%%.*}; mkdir -p "$d"; printf '%s' "$n" > "$d/$n"; echo "$(sha "$n")  $n" > "$d/$n.sha256"
  done
}
run() { OUT=$("$PK" "$@" 2>"$T/err"); CODE=$?; ERR=$(cat "$T/err"); }

setup
run brew v1.5.0 --assets "$DIST" --root "$ROOT"
f=$(cat "$ROOT/Formula/mouser.rb" 2>/dev/null); c=$(cat "$ROOT/Casks/mouser.rb" 2>/dev/null)
good=1; [ "$CODE" = 0 ] || good=0
for n in "${NAMES[@]}"; do
  case $n in *.tar.gz) t=$f ;; *) t=$c ;; esac
  [[ $t == *"sha256 \"$(sha "$n")\""* && $t == *"/releases/download/v1.5.0/$n"* ]] || good=0
done
[[ $f$c != *'sha256 ""'* && $f$c != *on_intel* && $f$c != *x86_64* ]] || good=0
[[ $f == *'depends_on arch: :arm64'* && $c == *'depends_on arch: :arm64'* ]] || good=0
run check "$ROOT"; [ "$CODE" = 0 ] && [ -z "$ERR" ] || good=0
if command -v ruby >/dev/null 2>&1; then ruby -c "$ROOT/Formula/mouser.rb" >/dev/null && ruby -c "$ROOT/Casks/mouser.rb" >/dev/null || good=0; fi
[ $good = 1 ] && ok "brew writes the Apple Silicon hash and url, and check passes" || no "brew writes the Apple Silicon hash and url ($ERR)"
rm -rf "$T"

setup; rm "$DIST/Mouser-aarch64-apple-darwin/Mouser-aarch64-apple-darwin.dmg"
run brew 1.5.0 --assets "$DIST" --root "$ROOT"
[ "$CODE" = 1 ] && [[ $ERR == *"Mouser-aarch64-apple-darwin.dmg is not in"* ]] && [ ! -e "$ROOT/Formula" ] && [ ! -e "$ROOT/Casks" ] \
  && ok "a missing asset writes nothing" || no "a missing asset writes nothing ($CODE: $ERR)"
rm -rf "$T"

setup; printf changed > "$DIST/mouser-aarch64-apple-darwin/mouser-aarch64-apple-darwin.tar.gz"
run brew 1.5.0 --assets "$DIST" --root "$ROOT"
[ "$CODE" = 1 ] && [[ $ERR == *"does not match its .sha256"* ]] && ok "a file that does not match its .sha256 is refused" || no "sha256 mismatch ($CODE: $ERR)"
rm -rf "$T"

setup; mkdir "$DIST/again"; printf other > "$DIST/again/Mouser-aarch64-apple-darwin.dmg"
run brew 1.5.0 --assets "$DIST" --root "$ROOT"
[ "$CODE" = 1 ] && [[ $ERR == *"different contents"* ]] && ok "two different copies are refused" || no "two copies ($CODE: $ERR)"
rm -rf "$T"

setup; run brew 1.5 --assets "$DIST" --root "$ROOT"
[ "$CODE" = 1 ] && [[ $ERR == *"not a version"* ]] && ok "a bad version is refused" || no "bad version ($CODE: $ERR)"
rm -rf "$T"

setup; "$PK" brew 1.5.0 --assets "$DIST" --root "$ROOT" >/dev/null
sed -i "0,/sha256 \"[0-9a-f]*\"/s//sha256 \"\"/" "$ROOT/Formula/mouser.rb"
sed -i 's#v1.5.0/Mouser-aarch64#v1.4.0/Mouser-aarch64#' "$ROOT/Casks/mouser.rb"
run check "$ROOT"
[ "$CODE" = 1 ] && [ "$(printf '%s\n' "$ERR" | wc -l)" = 2 ] && [[ $ERR == *"formula: sha256 is ''"* ]] && [[ $ERR == *"cask: url"* ]] \
  && ok "check catches an empty hash and a wrong url" || no "check empty hash / wrong url ($CODE: $ERR)"
"$PK" brew 1.5.0 --assets "$DIST" --root "$ROOT" >/dev/null
printf '  on_intel do\n  end\n' >> "$ROOT/Casks/mouser.rb"; sed -i '/depends_on arch/d' "$ROOT/Formula/mouser.rb"
run check "$ROOT"
[ "$CODE" = 1 ] && [[ $ERR == *"cask: has an Intel block"* ]] && [[ $ERR == *"formula: no depends_on arch: :arm64"* ]] \
  && ok "check catches an Intel block and a missing arm64 requirement" || no "check intel/arm64 ($CODE: $ERR)"
rm -rf "$T"

T=$(mktemp -d); run check "$HERE/.."
[ "$CODE" = 0 ] && ok "the committed files are sound" || no "the committed files ($ERR)"
rm -rf "$T"

echo "$pass passed, $failed failed"
[ "$failed" = 0 ]
