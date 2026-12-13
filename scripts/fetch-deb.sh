#!/usr/bin/env bash
# Resolve and download the official Claude Desktop .deb from Anthropic's apt
# repository, verifying the whole chain of trust on the way:
#
#   keys/claude-desktop-archive-keyring.asc  (fingerprint pinned below)
#     -> Release.gpg signature over Release
#       -> SHA256 of dists/stable/main/binary-<arch>/Packages listed in Release
#         -> SHA256 of the .deb listed in Packages
#
# Usage:
#   scripts/fetch-deb.sh latest                      # print newest version published for every arch
#   scripts/fetch-deb.sh download <arch> [version] [outdir]
#                                                    # arch: amd64 | arm64; version defaults to latest
#
# Environment:
#   CLAUDE_REPO_URL   override the repository base URL (default: Anthropic's stable repo)
#   ARCHES            space-separated arches that must all carry a version for `latest` (default: "amd64 arm64")
set -euo pipefail

REPO_URL="${CLAUDE_REPO_URL:-https://downloads.claude.ai/claude-desktop/apt/stable}"
SUITE="stable"
COMPONENT="main"
# Published at https://code.claude.com/docs/en/desktop-linux
KEY_FINGERPRINT="31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE"
ARCHES="${ARCHES:-amd64 arm64}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KEY_FILE="$HERE/../keys/claude-desktop-archive-keyring.asc"

log() { echo "[fetch-deb] $*" >&2; }
die() { echo "[fetch-deb] ERROR: $*" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

curl_get() { # url dest
  curl -fsSL --retry 5 --retry-delay 5 --retry-all-errors -o "$2" "$1"
}

# --- Release file -----------------------------------------------------------
verify_release() {
  [ -f "$KEY_FILE" ] || die "missing $KEY_FILE"
  export GNUPGHOME="$WORK/gnupg"
  mkdir -p "$GNUPGHOME" && chmod 700 "$GNUPGHOME"
  local fpr
  fpr="$(gpg --batch --show-keys --with-colons "$KEY_FILE" 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')"
  [ "$fpr" = "$KEY_FINGERPRINT" ] || die "key fingerprint mismatch: got '$fpr', expected $KEY_FINGERPRINT"
  gpg --batch --dearmor < "$KEY_FILE" > "$WORK/keyring.gpg"

  curl_get "$REPO_URL/dists/$SUITE/Release" "$WORK/Release"
  curl_get "$REPO_URL/dists/$SUITE/Release.gpg" "$WORK/Release.gpg"
  gpgv --quiet --keyring "$WORK/keyring.gpg" "$WORK/Release.gpg" "$WORK/Release" 2>"$WORK/gpgv.log" \
    || { cat "$WORK/gpgv.log" >&2; die "Release signature verification FAILED"; }
  log "Release signature OK ($KEY_FINGERPRINT)"

  local valid_until
  valid_until="$(sed -n 's/^Valid-Until: //p' "$WORK/Release")"
  if [ -n "$valid_until" ] && [ "$(date -d "$valid_until" +%s)" -lt "$(date +%s)" ]; then
    log "WARNING: Release file expired on $valid_until"
  fi
}

# --- Packages index for one arch ------------------------------------------
fetch_packages() { # arch -> $WORK/Packages.<arch>
  local arch="$1" path expected actual
  path="$COMPONENT/binary-$arch/Packages"
  expected="$(awk -v p="$path" '/^SHA256:/{s=1; next} /^[^ ]/{s=0} s && $3==p {print $1}' "$WORK/Release")"
  [ -n "$expected" ] || die "Release has no SHA256 entry for $path"
  curl_get "$REPO_URL/dists/$SUITE/$path" "$WORK/Packages.$arch"
  actual="$(sha256sum "$WORK/Packages.$arch" | cut -d' ' -f1)"
  [ "$actual" = "$expected" ] || die "Packages ($arch) checksum mismatch: $actual != $expected"
}

# Print "version<TAB>filename<TAB>sha256" for every claude-desktop stanza.
list_versions() { # arch
  awk -v RS= -F'\n' '
    {
      pkg=""; ver=""; file=""; sha=""
      for (i = 1; i <= NF; i++) {
        if ($i ~ /^Package: /)  pkg  = substr($i, 10)
        if ($i ~ /^Version: /)  ver  = substr($i, 10)
        if ($i ~ /^Filename: /) file = substr($i, 11)
        if ($i ~ /^SHA256: /)   sha  = substr($i, 9)
      }
      if (pkg == "claude-desktop" && ver != "" && file != "" && sha != "")
        printf "%s\t%s\t%s\n", ver, file, sha
    }' "$WORK/Packages.$1"
}

latest_common_version() {
  local arch first=1
  for arch in $ARCHES; do
    fetch_packages "$arch"
    list_versions "$arch" | cut -f1 | sort -u > "$WORK/versions.$arch"
    if [ $first = 1 ]; then cp "$WORK/versions.$arch" "$WORK/common"; first=0
    else comm -12 "$WORK/common" "$WORK/versions.$arch" > "$WORK/common.tmp"; mv "$WORK/common.tmp" "$WORK/common"; fi
  done
  local v
  v="$(sort -V "$WORK/common" | tail -n1)"
  [ -n "$v" ] || die "no version is published for all of: $ARCHES"
  echo "$v"
}

cmd_latest() {
  verify_release
  latest_common_version
}

cmd_download() {
  local arch="${1:-}" version="${2:-}" outdir="${3:-.}"
  case "$arch" in amd64|arm64) ;; *) die "arch must be amd64 or arm64" ;; esac
  verify_release
  fetch_packages "$arch"
  if [ -z "$version" ]; then
    version="$(list_versions "$arch" | cut -f1 | sort -V | tail -n1)"
  fi
  local line file sha dest
  line="$(list_versions "$arch" | awk -F'\t' -v v="$version" '$1==v' | tail -n1)"
  [ -n "$line" ] || die "version $version not found for $arch"
  file="$(cut -f2 <<<"$line")"; sha="$(cut -f3 <<<"$line")"
  case "$file" in pool/*.deb) ;; *) die "unexpected Filename in index: $file" ;; esac
  mkdir -p "$outdir"
  dest="$outdir/$(basename "$file")"
  log "downloading $REPO_URL/$file"
  curl_get "$REPO_URL/$file" "$dest.part"
  echo "$sha  $dest.part" | sha256sum -c --quiet - || { rm -f "$dest.part"; die "deb checksum mismatch"; }
  mv "$dest.part" "$dest"
  log "verified $dest (sha256 $sha)"
  echo "$dest"
}

case "${1:-}" in
  latest)   shift; cmd_latest "$@" ;;
  download) shift; cmd_download "$@" ;;
  *) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
