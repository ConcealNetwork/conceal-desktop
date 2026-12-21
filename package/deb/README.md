# Debian / Ubuntu PPA packaging (22.04, 24.04, and 26.04)

This directory contains the Debian packaging files used to build `conceal-desktop`
for Ubuntu 22.04 (`jammy`), 24.04 (`noble`), and 26.04 (`resolute`) (`amd64`,
x86-64 with AES-NI).

## Files

- `control`: package metadata, `Build-Depends`, and `${shlibs:Depends}` for runtime libraries.
- `rules`: `dh` with CMake (`-DSTATIC=OFF`), LTO disabled (`optimize=-lto`), portable `-march=x86-64`, `/usr/lib/qt5/bin/lrelease`, and direct install of `/usr/bin/conceal-desktop`, the desktop entry, and the icon.
- `copyright`: DEP-5 copyright covering MIT (`conceal-desktop` and `conceal-core`), LGPL-2.1+ (`libqrencode`), GPL-3 with Qt exception (`src/languages/qt/*`), LGPL-3+ (`cryptonote` files), BSD-3-clause (`miniupnpc`), and Apache-2.0 (`parallel_hashmap`).
- `changelog`: template entry; CI replaces version and series with `<ver>-<rev>~<codename>1`.
- `source/format`: `3.0 (quilt)`.

The repository has no top-level `debian/` directory. Builds copy `package/deb`
to `debian/` (without this `README.md`), and `/debian/` is gitignored.

## Installed files and user data

- `/usr/bin/conceal-desktop`
- `/usr/share/applications/conceal-desktop.desktop`
- `/usr/share/pixmaps/conceal-desktop.png`
- `/usr/share/doc/conceal-desktop/copyright`

There are no Debian maintainer scripts. Installing, upgrading, or removing the
package never touches `~/.conceal`.

## Build a local `.deb` on Ubuntu

From a checkout on the target Ubuntu release (with `cryptonote/` cloned from
`ConcealNetwork/conceal-core`):

```bash
sudo apt-get update
sudo apt-get install -y build-essential dpkg-dev debhelper cmake \
  qtbase5-dev qttools5-dev-tools libqt5charts5-dev libboost-all-dev lintian

. /etc/os-release
pkgver=$(sed -n 's/^set(CN_VERSION \(.*\))$/\1/p' CryptoNoteWallet.cmake)
version="$pkgver-0~${VERSION_CODENAME}1"

rm -rf debian && cp -r package/deb debian && rm debian/README.md
sed -i "1s/^conceal-desktop ([^)]*) [^;]*;/conceal-desktop ($version) $VERSION_CODENAME;/" debian/changelog
DEB_BUILD_OPTIONS="parallel=2 noddebs" dpkg-buildpackage -b -us -uc
```

Install and verify locally:

```bash
sudo apt install ../conceal-desktop_*_amd64.deb
conceal-desktop --version
sudo apt remove conceal-desktop
```

Remove the untracked `debian/` and `build/` directories afterwards.

## Launchpad PPA workflow

`.github/workflows/ppa-source.yml` (`workflow_dispatch` only) prepares unsigned
`3.0 (quilt)` source packages (`ppa-source-jammy`, `ppa-source-noble`,
`ppa-source-resolute`), validates offline `.deb` builds (`lintian`,
`desktop-file-validate`), and runs a clean-container install/remove smoke test.
No GPG keys or Launchpad credentials are stored in CI.

Because Launchpad builders have no network access, CI exports both this
repository and `conceal-core` (into `cryptonote/`) once into a single
deterministic `conceal-desktop_<ver>.orig.tar.gz` shared across all three
series, and strips prebuilt `.qm` files so `/usr/lib/qt5/bin/lrelease`
regenerates them cleanly from `.ts` during the binary build.

### Important `.orig.tar.gz` rule

Launchpad permanently remembers the first `conceal-desktop_<ver>.orig.tar.gz`
uploaded to a PPA for a given upstream version. Because the tarball bundles both
`conceal-desktop` and `conceal-core`:

- Never upload a `-0~<series>1` test build to the production PPA if a later
  `-1~<series>1` release will use the same upstream version from a newer commit;
  send test uploads to a separate test PPA instead.
- For a packaging-only retry of an already uploaded upstream version, bump
  `PPA_UPLOAD_SUFFIX=2` (or higher) in `.env`; `publish-latest.sh` passes `-sd`
  so Launchpad reuses the existing `.orig.tar.gz`.

### Download, sign, and upload locally

Prerequisites: upload permission on the target Launchpad PPA, a GPG key
registered on your Launchpad account, `gh` logged in, and:

```bash
sudo apt-get install -y dpkg-dev debhelper dput python3 gnupg
```

1. Copy `.env.example` to `.env` (gitignored) and fill in `PPA_GITHUB_REPO`,
   `PPA_TARGET`, `PPA_DEBFULLNAME`, `PPA_DEBEMAIL`, and `PPA_GPG_KEY_ID`.
2. Trigger the workflow from the release tag (gives revision `1`) or a branch
   (gives revision `0` for test PPAs):

   ```bash
   gh workflow run ppa-source.yml -R <owner>/<repo> --ref <tag-or-branch>
   ```

3. Verify the downloaded artifacts without signing or uploading:

   ```bash
   bash scripts/ppa/publish-latest.sh --dry-run
   bash scripts/ppa/publish-latest.sh --dry-run --run <run-id>
   ```

4. Sign and upload (one series or all configured series):

   ```bash
   bash scripts/ppa/publish-latest.sh --series noble
   bash scripts/ppa/publish-latest.sh
   ```

`publish-latest.sh` verifies `SHA256SUMS` and cross-series `.orig.tar.gz` byte
identity, keeps `debian/control` `Maintainer:` stable, updates only the top
`debian/changelog` trailer with `.env` identity/timestamp, signs via
`dpkg-buildpackage -S -d`, and uploads with `dput`.
