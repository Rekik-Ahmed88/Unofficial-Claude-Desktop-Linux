#!/usr/bin/env bash
# Sign RPMs with this project's OpenPGP key. Fedora 43+ (RPM 6) refuses to
# install unsigned packages by default, so released RPMs must be signed.
#
# Usage: RPM_SIGNING_KEY="$(cat private.asc)" scripts/sign-rpm.sh <rpm>...
#
# Environment:
#   RPM_SIGNING_KEY   ASCII-armored private key (no passphrase). In CI this
#                     comes from the repository secret of the same name.
#   RPM_PUBLIC_KEY    public key file to check the signature against
#                     (default: keys/RPM-GPG-KEY-unofficial-claude-desktop.asc)
set -euo pipefail
LOG_TAG=sign-rpm
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$HERE/lib.sh"

[ $# -gt 0 ] || die "usage: sign-rpm.sh <rpm>..."
[ -n "${RPM_SIGNING_KEY:-}" ] || die "RPM_SIGNING_KEY is not set"
command -v rpmsign >/dev/null || die "rpmsign not found"
PUBLIC_KEY="${RPM_PUBLIC_KEY:-$HERE/../keys/RPM-GPG-KEY-unofficial-claude-desktop.asc}"

GNUPGHOME="$(mktemp -d)"
export GNUPGHOME
DBPATH="$(mktemp -d)"
trap 'gpgconf --kill all >/dev/null 2>&1 || true; rm -rf "$GNUPGHOME" "$DBPATH"' EXIT
chmod 700 "$GNUPGHOME"

printf '%s\n' "$RPM_SIGNING_KEY" | gpg --batch --quiet --import
FPR="$(gpg --batch --with-colons --list-secret-keys | awk -F: '/^fpr/{print $10; exit}')"
[ -n "$FPR" ] || die "no secret key found in RPM_SIGNING_KEY"

# The committed public key must belong to the signing key, otherwise users
# would import a key that cannot verify the packages.
if [ -f "$PUBLIC_KEY" ]; then
  PUB_FPR="$(gpg --batch --show-keys --with-colons "$PUBLIC_KEY" 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')"
  [ "$PUB_FPR" = "$FPR" ] || die "signing key $FPR does not match $PUBLIC_KEY ($PUB_FPR)"
fi

for rpm in "$@"; do
  log "signing $(basename "$rpm") with $FPR"
  rpmsign --addsign \
    --define "_gpg_name $FPR" \
    --define "_gpg_path $GNUPGHOME" \
    --define "__gpg /usr/bin/gpg" \
    "$rpm" >/dev/null
done

# Verify with a throwaway rpmdb that only trusts the published key.
if [ -f "$PUBLIC_KEY" ]; then
  rpmkeys --dbpath "$DBPATH" --import "$PUBLIC_KEY"
  for rpm in "$@"; do
    rpmkeys --dbpath "$DBPATH" --checksig "$rpm" | tee /dev/stderr | grep -q 'signatures OK' \
      || die "signature check failed for $rpm"
  done
fi
