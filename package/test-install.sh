#!/usr/bin/env bash
# Install and remove a conceal-desktop package, then check that pacman pulled
# the runtime libraries and left user data alone.
#
# Runs as root and installs packages system-wide, so use it only in a
# disposable container (the packaging workflow does).
#
# Usage: test-install.sh <package.pkg.tar.zst>
set -euo pipefail

pkg=$(realpath "$1")
name=conceal-desktop
bin=/usr/bin/$name
licenses=(LICENSE LICENSE.libqrencode LICENSE.conceal-core LICENSE.miniupnpc LICENSE.parallel_hashmap)

fail() { echo "FAIL: $*" >&2; exit 1; }
step() { echo; echo "== $*"; }

has_runtime() {
  ldconfig -p | grep -q 'libboost_program_options\.so' || return 1
  ldconfig -p | grep -q 'libQt5Widgets\.so' || return 1
}

check_files() {
  [[ -f $bin && ! -L $bin ]] || fail "$bin missing or not a real file"
  [[ $(stat -c %a "$bin") == 755 ]] || fail "$bin mode is not 755"
  if ldd "$bin" | grep -q 'not found'; then
    ldd "$bin"
    fail "$bin has unresolved libraries"
  fi
  [[ -f /usr/share/applications/$name.desktop ]] || fail "desktop entry missing"
  grep -qx "Exec=$name" "/usr/share/applications/$name.desktop" || fail "desktop entry Exec is not $name"
  [[ -f /usr/share/pixmaps/$name.png ]] || fail "icon missing"
  local f
  for f in "${licenses[@]}"; do
    [[ -f /usr/share/licenses/$name/$f ]] || fail "license $f missing"
  done
  echo "binary present, mode 755, all libraries resolved; desktop entry, icon, licenses present"
}

# --version exits from the command-line parser before settings, logs, or the
# data directory are touched, so no ~/.conceal may appear in the scratch HOME.
smoke() {
  local version=$1 scratch out
  scratch=$(mktemp -d)
  out=$(cd "$scratch" && HOME=$scratch QT_QPA_PLATFORM=offscreen timeout 20 "$bin" --version 2>&1) \
    || fail "$name --version failed or timed out"
  echo "$name: $out"
  grep -qF "Conceal Desktop ${version%-*}" <<< "$out" || fail "$name --version does not report ${version%-*}"
  [[ ! -e $scratch/.conceal ]] || fail "--version created a data directory"
  rm -rf "$scratch"
}

step "before install"
! has_runtime || fail "Boost or Qt runtime is already installed; dependency pull cannot be checked"
mkdir -p "$HOME/.conceal"
echo keep > "$HOME/.conceal/package-test-marker"
echo "no Boost/Qt runtime present; marker written to $HOME/.conceal"

step "install $(basename "$pkg")"
pacman -U --noconfirm "$pkg"
has_runtime || fail "Boost or Qt runtime was not installed as a dependency"
version=$(pacman -Q "$name" | cut -d' ' -f2)
[[ $version == "$(pacman -Qp "$pkg" | cut -d' ' -f2)" ]] || fail "installed version mismatch"
check_files
smoke "$version"

step "remove"
pacman -R --noconfirm "$name"
[[ ! -e $bin ]] || fail "$bin still present after removal"
[[ ! -e /usr/share/applications/$name.desktop ]] || fail "desktop entry still present after removal"
[[ -f $HOME/.conceal/package-test-marker ]] || fail "removal deleted user data"
echo "package removed; $HOME/.conceal kept"

step "PASS"
