# Unofficial Claude Desktop for Linux (RPM & AppImage)

Automatic, unofficial repackaging of **Anthropic's official Claude Desktop for Linux** into
**RPM** (Fedora, RHEL 9+, openSUSE) and **AppImage** (any distribution) packages, for
**x86_64** and **aarch64**.

> [!WARNING]
> This project is **not affiliated with, endorsed by, or supported by Anthropic**.
> Claude Desktop is proprietary software owned by Anthropic. This repository only
> contains scripts; the application files inside each release are taken unchanged
> from Anthropic's official `.deb` package. If you run Debian or Ubuntu, use the
> [official apt repository](https://code.claude.com/docs/en/desktop-linux) instead.

## Download

Get the latest packages from the **[Releases page](../../releases/latest)**.

### dnf repository (Fedora, RHEL, CentOS Stream, AlmaLinux, Rocky): recommended

```bash
sudo curl -fsSLo /etc/yum.repos.d/claude-desktop-unofficial.repo https://rekik-ahmed88.github.io/Unofficial-Claude-Desktop-Linux/claude-desktop-unofficial.repo
sudo dnf install claude-desktop
```

dnf asks once to accept the signing key (`8F9A 430B EC06 07A1 1132  C0CB 0D92 601B 2B36 7CD0`).
New versions then arrive with your regular `sudo dnf upgrade`. Both the packages and the
repository metadata are signed.

The repository holds only the newest version. Older RPMs stay on the Releases page.

### RPM file (openSUSE, or without the repository)

openSUSE's zypper can't use the dnf repository above: the packages are stored on GitHub
Releases, and zypper doesn't follow the links to them. Install the file directly instead.

RPMs are signed (Fedora 43+ refuses unsigned packages). Import the key once:

```bash
sudo rpm --import https://raw.githubusercontent.com/Rekik-Ahmed88/Unofficial-Claude-Desktop-Linux/main/keys/RPM-GPG-KEY-unofficial-claude-desktop.asc
```

Key fingerprint: `8F9A 430B EC06 07A1 1132  C0CB 0D92 601B 2B36 7CD0`

Then install the RPM for your architecture:

```bash
sudo dnf install ./claude-desktop-*.x86_64.rpm      # Fedora / RHEL
sudo zypper install ./claude-desktop-*.x86_64.rpm   # openSUSE
```

To update, download the new RPM from Releases and install it the same way.

### AppImage

```bash
chmod +x Claude_Desktop-*-x86_64.AppImage
./Claude_Desktop-*-x86_64.AppImage
```

On first launch the AppImage adds a **Claude (AppImage)** entry to your application
menu and registers itself as the handler for `claude://` links. Sign-in finishes in the
browser and returns to the app through that link. To opt out, set
`CLAUDE_APPIMAGE_INTEGRATE=0`.

The AppImage embeds update information, so
[AppImageUpdate](https://github.com/AppImageCommunity/AppImageUpdate) and
[Gear Lever](https://flathub.org/apps/it.mijorus.gearlever) can update it in place.

**Sandbox:** the AppImage format cannot carry Chromium's setuid sandbox helper, so it
relies on unprivileged user namespaces. Where those are disabled (for example,
Ubuntu 24.04+ restricts them with AppArmor), the AppImage starts with `--no-sandbox` and
prints a warning. Set `CLAUDE_APPIMAGE_SANDBOX=on` to never do that, or `off` to always do it.
The RPM ships the setuid helper and is always sandboxed.

## Known limitations

Anthropic officially supports only Debian and Ubuntu. On other distributions:

* **Cowork** needs QEMU, UEFI firmware and KVM. The RPM *recommends* the matching
  packages, but the app looks for firmware at Debian paths (`/usr/share/OVMF/...`), so
  Cowork may not work on every RPM distribution.
* **Computer Use** and **dictation** are not available on Linux at all (upstream limitation).
* The app may suggest `apt` commands in some error messages; use your own package manager.

## How it works

```
Anthropic apt repo (downloads.claude.ai)
   │   Release ──signature checked with Anthropic's key (31DD DE24 … 1A7E CACE)
   │   └─ Packages ──SHA256 from Release
   │       └─ claude-desktop_<ver>_<arch>.deb ──SHA256 from Packages
   ▼
scripts/fetch-deb.sh ──► scripts/build-rpm.sh ──► scripts/sign-rpm.sh
                    └──► scripts/build-appimage.sh
   ▼
GitHub Release v<ver>: RPMs, AppImages (+ .zsync), SHA256SUMS, RPM public key
   ▼
scripts/build-repo.sh ──► GitHub Pages: signed dnf metadata whose package
                          links point at the release assets (xml:base)
```

[`.github/workflows/release.yml`](.github/workflows/release.yml) runs **every 4 hours**.
It finds the newest version Anthropic publishes for both architectures. If there is no
release with that tag yet, it does the following:

1. Builds on native x86_64 and arm64 runners.
2. Installs each RPM in a clean Fedora container as a release gate, and in openSUSE
   Tumbleweed as an informational check.
3. Publishes a release named after the upstream version (for example `v19.9903.1`).
4. Runs [`pages.yml`](.github/workflows/pages.yml), which re-indexes the release's RPMs,
   signs the metadata, deploys it to GitHub Pages, and then runs `dnf install claude-desktop`
   from the live repository in Fedora.

The scheduled job also re-enables itself, so GitHub does not switch it off after 60
days without commits.

### Build locally

```bash
# Debian/Ubuntu: sudo apt install rpm zsync curl gpg
# Fedora:        sudo dnf install rpm-build zsync curl gnupg2 binutils
scripts/fetch-deb.sh latest                                   # prints e.g. 19.9903.1
deb=$(scripts/fetch-deb.sh download amd64 "" debs)           # amd64 or arm64
scripts/build-rpm.sh "$deb" dist
scripts/build-appimage.sh "$deb" dist
```

AppImages must be built on a machine with the same architecture as the target (or set
`APPIMAGETOOL`). Local RPMs are unsigned unless you run `scripts/sign-rpm.sh` with your
own key.

## Maintaining

| Task | How |
|---|---|
| Republish the dnf repository | **Actions → Publish dnf repository → Run workflow** |
| Force a build now | **Actions → Build and release → Run workflow** |
| Rebuild an existing version | Run workflow with **force** checked (assets are replaced) |
| Packaging-only fix | Run workflow with **force** and a higher **rpm_release** |
| Rotate the RPM key | Generate a new key, commit its public half to `keys/RPM-GPG-KEY-unofficial-claude-desktop.asc`, and store the private half (ASCII-armored, no passphrase) in the `RPM_SIGNING_KEY` repository secret |

## License

The scripts in this repository are released under the [MIT License](LICENSE).
Claude Desktop itself is © Anthropic PBC and subject to Anthropic's terms; it is not
covered by this license.
