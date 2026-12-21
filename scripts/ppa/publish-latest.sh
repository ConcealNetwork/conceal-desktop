#!/usr/bin/env bash
# Download unsigned PPA source artifacts from a workflow run,
# sign them for the local Launchpad account, and dput them.
# See package/deb/README.md.
set -euo pipefail

die() {
  printf 'error: %s\n' "$1" >&2
  exit 1
}

usage() {
  cat <<'EOF'
usage: publish-latest.sh [--dry-run] [--run RUN_ID] [--from DIR] [--series jammy,noble,resolute]

Downloads the ppa-source-* artifacts from a successful PPA source packages run.
The default run is the latest success. --run selects one run.
--from DIR uses an already downloaded source directory (flat or ppa-source-* subdirs).
The script verifies SHA256SUMS and cross-series .orig.tar.gz identity, rewrites
only the top debian/changelog trailer from .env, signs the source, and runs dput.
EOF
}

root=$(cd "$(dirname "$0")/../.." && pwd)
# shellcheck source=load-env.sh
source "$root/scripts/ppa/load-env.sh"
load_ppa_env "$root/.env"

dry_run=0
from_dir=""
run_id=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) dry_run=1; shift ;;
    --run)
      [[ $# -ge 2 ]] || die "--run needs a workflow run id"
      run_id=$2
      shift 2
      ;;
    --from)
      [[ $# -ge 2 ]] || die "--from needs a path"
      from_dir=$2
      shift 2
      ;;
    --series)
      [[ $# -ge 2 ]] || die "--series needs a value"
      PPA_SERIES=$2
      shift 2
      ;;
    -h | --help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

if [[ -n "${PPA_UPLOAD_SUFFIX:-}" && ! "$PPA_UPLOAD_SUFFIX" =~ ^[1-9][0-9]*$ ]]; then
  die "PPA_UPLOAD_SUFFIX must be a positive integer"
fi
if [[ -n "${PPA_DEBIAN_REVISION:-}" && ! "$PPA_DEBIAN_REVISION" =~ ^[0-9]+$ ]]; then
  die "PPA_DEBIAN_REVISION must be a non-negative integer"
fi

if [[ "$dry_run" -eq 0 ]]; then
  [[ -n "${PPA_TARGET:-}" ]] || die "set PPA_TARGET in .env (ppa:<user>/<archive>)"
  [[ "$PPA_TARGET" =~ ^ppa:[A-Za-z0-9][A-Za-z0-9+-]*/[A-Za-z0-9][A-Za-z0-9+.-]+$ ]] || die "PPA_TARGET must look like ppa:<user>/<archive>"
  [[ -n "${PPA_DEBFULLNAME:-}" && -n "${PPA_DEBEMAIL:-}" ]] || die "set PPA_DEBFULLNAME and PPA_DEBEMAIL in .env"
  [[ -n "${PPA_GPG_KEY_ID:-}" ]] || die "set PPA_GPG_KEY_ID in .env"
  [[ "$PPA_DEBFULLNAME" != *$'\n'* && "$PPA_DEBFULLNAME" != *"<"* && "$PPA_DEBFULLNAME" != *">"* ]] || die "maintainer name is invalid"
  email_re='^[^[:space:]<>]+@[^[:space:]<>]+$'
  [[ "$PPA_DEBEMAIL" =~ $email_re ]] || die "maintainer email is invalid"
  command -v dput >/dev/null || die "dput is not installed"
  command -v dpkg-source >/dev/null || die "dpkg-source is not installed"
  command -v dpkg-buildpackage >/dev/null || die "dpkg-buildpackage is not installed"
  command -v python3 >/dev/null || die "python3 is not installed"
  export DEBFULLNAME="$PPA_DEBFULLNAME" DEBEMAIL="$PPA_DEBEMAIL"
fi

series_raw=${PPA_SERIES:-jammy noble resolute}
series_raw=${series_raw//,/ }
read -r -a series_allow <<< "$series_raw"

allowed_series() {
  local candidate=$1
  local item
  for item in "${series_allow[@]}"; do
    [[ "$item" == "$candidate" ]] && return 0
  done
  return 1
}

series_of() {
  case "$1" in
    *~jammy*) printf '%s\n' jammy ;;
    *~noble*) printf '%s\n' noble ;;
    *~resolute*) printf '%s\n' resolute ;;
    *) return 1 ;;
  esac
}

artifact_series() {
  case "$1" in
    22 | 22.04 | jammy) printf '%s\n' jammy ;;
    24 | 24.04 | noble) printf '%s\n' noble ;;
    26 | 26.04 | resolute) printf '%s\n' resolute ;;
    *) return 1 ;;
  esac
}

copy_source_files() {
  local dir=$1
  local file base
  if [[ -f "$dir/SHA256SUMS" ]]; then
    (cd "$dir" && sha256sum -c SHA256SUMS) || die "source checksum mismatch in $dir"
  fi
  shopt -s nullglob
  for file in "$dir"/*.dsc "$dir"/*.orig.tar.* "$dir"/*.debian.tar.* "$dir"/*_source.changes "$dir"/*_source.buildinfo; do
    base=$(basename "$file")
    if [[ -f "$incoming/$base" ]]; then
      cmp -s "$file" "$incoming/$base" || die "source files from different artifacts disagree: $base"
      continue
    fi
    cp "$file" "$incoming/$base"
  done
  shopt -u nullglob
}

out=${PPA_DIST_DIR:-$root/dist/ppa}
incoming=$out/incoming
rm -rf "$out"
mkdir -p "$incoming"

tmp=""
cleanup() {
  if [[ -n "$tmp" && -d "$tmp" ]]; then
    rm -rf "$tmp"
  fi
}
trap cleanup EXIT

if [[ -n "$from_dir" ]]; then
  from_dir=$(cd "$from_dir" && pwd)
  shopt -s nullglob
  subdirs=("$from_dir"/ppa-source-*)
  shopt -u nullglob
  if [[ ${#subdirs[@]} -gt 0 ]]; then
    for subdir in "${subdirs[@]}"; do
      [[ -d "$subdir" ]] || continue
      copy_source_files "$subdir"
    done
  else
    copy_source_files "$from_dir"
  fi
else
  [[ -z "$run_id" || "$run_id" =~ ^[0-9]+$ ]] || die "--run must be a numeric workflow run id"
  [[ -n "${PPA_GITHUB_REPO:-}" ]] || die "set PPA_GITHUB_REPO in .env (<owner>/<name>)"
  [[ "$PPA_GITHUB_REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "PPA_GITHUB_REPO must look like <owner>/<name>"
  declare -A seen_series=()
  wanted_series=()
  for raw in "${series_allow[@]}"; do
    [[ -n "$raw" ]] || continue
    name=$(artifact_series "$raw") || die "unknown Ubuntu series: $raw"
    [[ -n "${seen_series[$name]:-}" ]] && continue
    seen_series[$name]=1
    wanted_series+=("$name")
  done
  [[ ${#wanted_series[@]} -gt 0 ]] || die "PPA_SERIES is empty"
  command -v gh >/dev/null 2>&1 || die "install the gh CLI and log in before downloading workflow artifacts"
  tmp=$(mktemp -d)
  if [[ -z "$run_id" ]]; then
    run_id=$(gh run list --repo "$PPA_GITHUB_REPO" --workflow ppa-source.yml --status success --limit 1 --json databaseId --jq '.[0].databaseId') \
      || die "workflow run request failed"
  fi
  [[ "$run_id" =~ ^[0-9]+$ ]] || die "no successful PPA source workflow run"
  for name in "${wanted_series[@]}"; do
    gh run download "$run_id" --repo "$PPA_GITHUB_REPO" --name "ppa-source-$name" --dir "$tmp/$name" \
      || die "workflow artifact download failed for ppa-source-$name"
    copy_source_files "$tmp/$name"
  done
fi

mapfile -t dsc_files < <(find "$incoming" -maxdepth 1 -name 'conceal-desktop_*.dsc' | sort)
[[ ${#dsc_files[@]} -gt 0 ]] || die "workflow artifacts have no conceal-desktop PPA source package"

if [[ "$dry_run" -eq 1 ]]; then
  printf 'dry-run: %s source description(s) in %s\n' "${#dsc_files[@]}" "$incoming"
  for f in "${dsc_files[@]}"; do
    printf '  %s\n' "$(basename "$f")"
  done
  sha256sum "$incoming"/conceal-desktop_*.orig.tar.*
  exit 0
fi

mapfile -t changes_files < <(find "$incoming" -maxdepth 1 -name 'conceal-desktop_*_source.changes' | sort)
[[ ${#changes_files[@]} -gt 0 ]] || die "workflow artifacts have no source changes file"
changelog_date=$(date -R)

# Include .orig.tar.gz on first upload (-sa); omit on retries (-sd) so Launchpad
# reuses the existing orig tarball for the same upstream version.
orig_flag="-sa"
if [[ -n "${PPA_UPLOAD_SUFFIX:-}" && "$PPA_UPLOAD_SUFFIX" -gt 1 ]]; then
  orig_flag="-sd"
fi

for changes_file in "${changes_files[@]}"; do
  series=$(series_of "$(basename "$changes_file")") || die "source changes file has no Ubuntu series"
  allowed_series "$series" || continue
  base=${changes_file%_source.changes}
  dsc=${base}.dsc
  [[ -f "$dsc" ]] || die "source package is missing a dsc"
  orig_name=$(awk '/\.orig\.tar\./ { print $NF; exit }' "$dsc")
  [[ -n "$orig_name" && -f "$incoming/$orig_name" ]] || die "source package is missing an orig tarball"
  shopt -s nullglob
  debian_tars=("${base}.debian.tar."*)
  shopt -u nullglob
  [[ ${#debian_tars[@]} -eq 1 ]] || die "source package is missing a debian tarball"

  if [[ -n "${PPA_WORK_DIR:-}" ]]; then
    stage="$PPA_WORK_DIR/$series"
    rm -rf "$stage"
    mkdir -p "$stage"
  else
    stage=$(mktemp -d)
  fi

  cp "$dsc" "$incoming/$orig_name" "${debian_tars[0]}" "$stage/"
  (
    cd "$stage"
    dpkg-source --no-check -x "$(basename "$dsc")" src
  )

  # Keep debian/control Maintainer stable; update only the top changelog entry.
  export CHANGELOG="$stage/src/debian/changelog"
  export CHANGELOG_DATE="$changelog_date"
  python3 <<'PY'
import os
import re
from pathlib import Path

changelog = Path(os.environ["CHANGELOG"])
lines = changelog.read_text().splitlines()
if not lines:
    raise SystemExit("changelog is empty")

header = lines[0]
suffix = os.environ.get("PPA_UPLOAD_SUFFIX", "")
revision = os.environ.get("PPA_DEBIAN_REVISION", "")
if suffix:
    header, count = re.subn(
        r"~([a-z]+)\d+",
        lambda match: f"~{match.group(1)}{suffix}",
        header,
        count=1,
    )
    if count != 1:
        raise SystemExit("changelog series suffix was not updated")
if revision:
    header, count = re.subn(r"-(\d+)~", f"-{revision}~", header, count=1)
    if count != 1:
        raise SystemExit("changelog revision was not updated")
lines[0] = header

trailer = f" -- {os.environ['DEBFULLNAME']} <{os.environ['DEBEMAIL']}>  {os.environ['CHANGELOG_DATE']}"
for index in range(1, len(lines)):
    if lines[index].startswith(" -- "):
        lines[index] = trailer
        break
else:
    raise SystemExit("changelog has no maintainer trailer")

changelog.write_text("\n".join(lines) + "\n")
PY

  (
    cd "$stage/src"
    dpkg-buildpackage -S -d "$orig_flag" -k"$PPA_GPG_KEY_ID"
  )

  dest="$out/$series"
  mkdir -p "$dest"
  shopt -s nullglob
  built=("$stage"/conceal-desktop_*)
  shopt -u nullglob
  [[ ${#built[@]} -gt 0 ]] || die "signed source package was not produced"
  cp "${built[@]}" "$dest/"
  if [[ -z "${PPA_WORK_DIR:-}" ]]; then
    rm -rf "$stage"
  fi

  signed=$(find "$dest" -maxdepth 1 -name 'conceal-desktop_*_source.changes' | sort | tail -1)
  [[ -n "$signed" ]] || die "signed source changes file is missing"
  printf 'upload %s (%s)\n' "$(basename "$signed")" "$orig_flag"
  dput "$PPA_TARGET" "$signed"
done
