#!/usr/bin/env bash
# Build the dnf repository published on GitHub Pages.
#
# Only the metadata lives on Pages. Each package entry points at the RPM
# attached to the GitHub release (absolute URL through xml:base), so the
# 200 MB packages are never copied and Pages stays far below its size limit.
# dnf follows xml:base; zypper does not, so openSUSE users install the RPM
# from the release directly.
#
# Usage: scripts/build-repo.sh <version> <dir-with-rpms> <site-dir>
#
# Environment:
#   GITHUB_REPOSITORY  owner/repo (required)
#   RPM_SIGNING_KEY    ASCII-armored private key; signs repodata/repomd.xml
#   RPM_PUBLIC_KEY     public key to publish (default: keys/RPM-GPG-KEY-unofficial-claude-desktop.asc)
#   SITE_URL           public URL of the site
#                      (default: https://<owner>.github.io/<repo>)
set -euo pipefail
LOG_TAG=build-repo
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$HERE/lib.sh"

VERSION="${1:?usage: build-repo.sh <version> <rpm-dir> <site-dir>}"
RPM_DIR="${2:?usage: build-repo.sh <version> <rpm-dir> <site-dir>}"
SITE="${3:?usage: build-repo.sh <version> <rpm-dir> <site-dir>}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY must be owner/repo}"
[ -n "${RPM_SIGNING_KEY:-}" ] || die "RPM_SIGNING_KEY is not set"
command -v createrepo_c >/dev/null || die "createrepo_c not found (apt install createrepo-c)"

OWNER="${GITHUB_REPOSITORY%%/*}"
REPO="${GITHUB_REPOSITORY#*/}"
SITE_URL="${SITE_URL:-https://${OWNER,,}.github.io/$REPO}"
SITE_URL="${SITE_URL%/}"
RELEASES_URL="https://github.com/$GITHUB_REPOSITORY/releases/download/"
PUBLIC_KEY="${RPM_PUBLIC_KEY:-$HERE/../keys/RPM-GPG-KEY-unofficial-claude-desktop.asc}"
KEY_NAME_DEFAULT=RPM-GPG-KEY-unofficial-claude-desktop.asc
KEY_NAME="$KEY_NAME_DEFAULT"
REPO_ID="claude-desktop-unofficial"

shopt -s nullglob
rpms=("$RPM_DIR"/*.rpm)
[ ${#rpms[@]} -gt 0 ] || die "no RPMs in $RPM_DIR"

WORK="$(mktemp -d)"
GNUPGHOME="$WORK/gnupg"
export GNUPGHOME
trap 'gpgconf --kill all >/dev/null 2>&1 || true; rm -rf "$WORK"' EXIT
mkdir -p "$GNUPGHOME" && chmod 700 "$GNUPGHOME"

# Lay the packages out as they are on the release (tag/file) so that
# xml:base + location href is exactly the release download URL.
mkdir -p "$WORK/pkgs/v$VERSION"
for rpm in "${rpms[@]}"; do
  ln "$rpm" "$WORK/pkgs/v$VERSION/" 2>/dev/null || cp "$rpm" "$WORK/pkgs/v$VERSION/"
done

rm -rf "$SITE"
mkdir -p "$SITE/rpm"
log "indexing ${#rpms[@]} package(s) for v$VERSION"
createrepo_c --quiet --no-database --general-compress-type=gz \
  --baseurl "$RELEASES_URL" --outputdir "$SITE/rpm" "$WORK/pkgs"

# Sign repomd.xml so dnf/zypper can verify the metadata (repo_gpgcheck=1).
printf '%s\n' "$RPM_SIGNING_KEY" | gpg --batch --quiet --import
FPR="$(gpg --batch --with-colons --list-secret-keys | awk -F: '/^fpr/{print $10; exit}')"
PUB_FPR="$(gpg --batch --show-keys --with-colons "$PUBLIC_KEY" 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')"
if [ -z "$FPR" ] || [ "$FPR" != "$PUB_FPR" ]; then die "signing key ($FPR) does not match $PUBLIC_KEY ($PUB_FPR)"; fi
gpg --batch --yes --armor --detach-sign --local-user "$FPR" \
  -o "$SITE/rpm/repodata/repomd.xml.asc" "$SITE/rpm/repodata/repomd.xml"
gpg --batch --dearmor < "$PUBLIC_KEY" > "$WORK/pub.gpg"
gpgv --quiet --keyring "$WORK/pub.gpg" "$SITE/rpm/repodata/repomd.xml.asc" "$SITE/rpm/repodata/repomd.xml" \
  || die "repomd.xml signature does not verify"
cp "$PUBLIC_KEY" "$SITE/$KEY_NAME"
FPR_PRETTY="$(sed -E 's/(.{4})/\1 /g; s/ $//' <<<"$PUB_FPR")"

cat > "$SITE/$REPO_ID.repo" <<EOF
[$REPO_ID]
name=Claude Desktop (unofficial RPM repackage)
baseurl=$SITE_URL/rpm
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=$SITE_URL/$KEY_NAME
metadata_expire=6h
type=rpm-md
EOF

cat > "$SITE/index.html" <<EOF
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Claude Desktop (unofficial) RPM repository</title>
<style>
  body { font: 16px/1.5 system-ui, sans-serif; max-width: 46rem; margin: 2rem auto; padding: 0 1rem; color: #222; }
  pre { background: #f4f4f4; padding: .75rem 1rem; overflow-x: auto; border-radius: 6px; }
  .warn { border-left: 4px solid #d97706; padding: .25rem 1rem; background: #fffbeb; }
</style>
</head>
<body>
<h1>Claude Desktop: unofficial RPM repository</h1>
<p class="warn">Not affiliated with or supported by Anthropic. Packages are converted unchanged from
Anthropic's official Debian package by <a href="https://github.com/$GITHUB_REPOSITORY">$GITHUB_REPOSITORY</a>.</p>
<p>Current version: <strong>$VERSION</strong> (x86_64, aarch64)</p>
<h2>Fedora / RHEL / CentOS Stream / Alma / Rocky</h2>
<pre>sudo curl -fsSLo /etc/yum.repos.d/$REPO_ID.repo $SITE_URL/$REPO_ID.repo
sudo dnf install claude-desktop</pre>
<p>Updates then arrive with <code>sudo dnf upgrade</code>. dnf asks you once to accept the signing key:
<code>$FPR_PRETTY</code>.</p>
<h2>openSUSE</h2>
<p>zypper cannot use this repository (the packages are served from GitHub Releases, which zypper's
metadata handling does not support). Download the RPM from the
<a href="https://github.com/$GITHUB_REPOSITORY/releases/latest">latest release</a> instead.</p>
</body>
</html>
EOF
touch "$SITE/.nojekyll"
log "site written to $SITE ($SITE_URL)"
