#!/usr/bin/env bash
# Repackage the official Claude Desktop .deb as an AppImage. The application
# files are copied unchanged; only an AppRun launcher is added.
#
# Usage: scripts/build-appimage.sh <claude-desktop_X_arch.deb> [outdir]
#
# Environment:
#   APPIMAGETOOL      path to an appimagetool binary (default: download the
#                     pinned release below and verify its checksum)
#   UPDATE_INFO_REPO  "owner/repo" for embedded AppImageUpdate info
#                     (default: $GITHUB_REPOSITORY; unset = no update info)
set -euo pipefail
LOG_TAG=build-appimage
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$HERE/lib.sh"

APPIMAGETOOL_VERSION=1.9.1
declare -A APPIMAGETOOL_SHA256=(
  [x86_64]=ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0
  [aarch64]=f0837e7448a0c1e4e650a93bb3e85802546e60654ef287576f46c71c126a9158
)

DEB="${1:?usage: build-appimage.sh <deb> [outdir]}"
OUTDIR="$(mkdir -p "${2:-dist}" && cd "${2:-dist}" && pwd)"
UPDATE_INFO_REPO="${UPDATE_INFO_REPO:-${GITHUB_REPOSITORY:-}}"

VERSION="$(deb_field "$DEB" Version)"
ARCH="$(linux_arch "$(deb_field "$DEB" Architecture)")"
[ -n "$VERSION" ] || die "could not read version from $DEB"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
APPDIR="$WORK/AppDir"

# --- appimagetool -------------------------------------------------------------
if [ -z "${APPIMAGETOOL:-}" ]; then
  host_arch="$(uname -m)"
  sha="${APPIMAGETOOL_SHA256[$host_arch]:-}"
  [ -n "$sha" ] || die "no pinned appimagetool for host arch $host_arch; set APPIMAGETOOL"
  APPIMAGETOOL="$WORK/appimagetool"
  log "downloading appimagetool $APPIMAGETOOL_VERSION ($host_arch)"
  curl -fsSL --retry 5 --retry-all-errors -o "$APPIMAGETOOL" \
    "https://github.com/AppImage/appimagetool/releases/download/$APPIMAGETOOL_VERSION/appimagetool-$host_arch.AppImage"
  echo "$sha  $APPIMAGETOOL" | sha256sum -c --quiet - || die "appimagetool checksum mismatch"
  chmod +x "$APPIMAGETOOL"
fi

# --- AppDir -------------------------------------------------------------------
log "extracting $DEB ($VERSION, $ARCH)"
extract_deb "$DEB" "$APPDIR"
[ -x "$APPDIR/usr/lib/claude-desktop/claude-desktop" ] || die "unexpected package layout"
rm -rf "$APPDIR/usr/share/lintian"
# The setuid bit cannot survive in an AppImage; drop it so nothing pretends.
chmod 0755 "$APPDIR/usr/lib/claude-desktop/chrome-sandbox"

install -m 0755 "$HERE/../appimage/AppRun" "$APPDIR/AppRun"

DESKTOP_SRC="$APPDIR/usr/share/applications/com.anthropic.Claude.desktop"
[ -f "$DESKTOP_SRC" ] || die "desktop file missing from package"
{
  grep -v '^#' "$DESKTOP_SRC"
} > "$APPDIR/com.anthropic.Claude.desktop"
# appimagetool expects a single [Desktop Entry] group to carry the version.
sed -i "/^\[Desktop Entry\]/a X-AppImage-Version=$VERSION" "$APPDIR/com.anthropic.Claude.desktop"

ICON="$APPDIR/usr/share/icons/hicolor/256x256/apps/claude-desktop.png"
[ -f "$ICON" ] || ICON="$APPDIR/usr/lib/claude-desktop/resources/icon.png"
cp "$ICON" "$APPDIR/claude-desktop.png"
ln -sf claude-desktop.png "$APPDIR/.DirIcon"

# --- Build --------------------------------------------------------------------
NAME="Claude_Desktop-$VERSION-$ARCH.AppImage"
TOOL_ARGS=(--no-appstream)
if [ -n "$UPDATE_INFO_REPO" ]; then
  owner="${UPDATE_INFO_REPO%%/*}"; repo="${UPDATE_INFO_REPO#*/}"
  TOOL_ARGS+=(-u "gh-releases-zsync|$owner|$repo|latest|Claude_Desktop-*-$ARCH.AppImage.zsync")
  command -v zsyncmake >/dev/null || log "WARNING: zsyncmake not found; no .zsync file will be written"
fi

log "running appimagetool"
(
  cd "$OUTDIR"
  ARCH="$ARCH" APPIMAGE_EXTRACT_AND_RUN=1 "$APPIMAGETOOL" "${TOOL_ARGS[@]}" "$APPDIR" "$OUTDIR/$NAME" >&2
)
[ -f "$OUTDIR/$NAME" ] || die "appimagetool did not produce $NAME"
log "built $OUTDIR/$NAME"
echo "$OUTDIR/$NAME"
