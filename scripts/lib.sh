# Shared helpers. Source, don't execute.
# shellcheck shell=bash

log() { echo "[${LOG_TAG:-build}] $*" >&2; }
die() { echo "[${LOG_TAG:-build}] ERROR: $*" >&2; exit 1; }

# Extract the data payload of a .deb into a directory. Uses dpkg-deb when it is
# available and falls back to ar + tar, so the scripts also run on Fedora/Arch.
extract_deb() { # deb destdir
  local deb="$1" dest="$2" member
  mkdir -p "$dest"
  if command -v dpkg-deb >/dev/null 2>&1; then
    dpkg-deb -x "$deb" "$dest"
    return
  fi
  member="$(ar t "$deb" | grep '^data\.tar')" || die "no data.tar in $deb"
  ar p "$deb" "$member" | tar -x --no-same-owner -C "$dest" -f - \
    --use-compress-program="$(decompressor_for "$member")"
}

# Print the control file of a .deb.
deb_control() { # deb
  local deb="$1" member
  if command -v dpkg-deb >/dev/null 2>&1; then
    dpkg-deb -f "$deb"
    return
  fi
  member="$(ar t "$deb" | grep '^control\.tar')" || die "no control.tar in $deb"
  ar p "$deb" "$member" | tar -x -O -f - --use-compress-program="$(decompressor_for "$member")" ./control
}

decompressor_for() {
  case "$1" in
    *.xz) echo "xz -d" ;; *.zst) echo "zstd -d" ;; *.gz) echo "gzip -d" ;; *.bz2) echo "bzip2 -d" ;; *) echo cat ;;
  esac
}

deb_field() { # deb field
  deb_control "$1" | sed -n "s/^$2: //p" | head -n1
}

# Map a Debian architecture to the RPM/AppImage name.
linux_arch() {
  case "$1" in
    amd64) echo x86_64 ;; arm64) echo aarch64 ;; *) die "unsupported arch: $1" ;;
  esac
}

# Files the deb's postinst copies into system locations at install time. The
# RPM ships them in place and the AppImage does not need them.
#   source (inside /usr/lib/claude-desktop/resources) -> target
# shellcheck disable=SC2034 # used by build-rpm.sh
SYSTEM_INTEGRATION_FILES=(
  "gnome-search-provider/com.anthropic.Claude.search-provider.ini:/usr/share/gnome-shell/search-providers/com.anthropic.Claude.search-provider.ini"
  "gnome-search-provider/com.anthropic.Claude.SearchProvider.service:/usr/share/dbus-1/services/com.anthropic.Claude.SearchProvider.service"
  "linux-mime/com.anthropic.Claude.xml:/usr/share/mime/packages/com.anthropic.Claude.xml"
)
