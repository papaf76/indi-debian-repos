# indi-debian-repos

Builds Debian 13 (trixie) packages, amd64 and arm64, from the latest releases of
[indi](https://github.com/indilib/indi) and
[indi-3rdparty](https://github.com/indilib/indi-3rdparty), plus
[PHD2](https://github.com/OpenPHDGuiding/phd2),, and serves them as an
APT repository on GitHub Pages. Packages are split like in the upstream Ubuntu PPA:
one per library and driver, plus the `indi-full` meta package. No upstream source is stored here.
Unofficial builds.

## Install the packages (Debian 13, amd64 or arm64)

Add the repository:

```bash
sudo apt update && sudo apt install -y curl ca-certificates
sudo curl -fsSL https://papaf76.github.io/indi-debian-repos/indi-repo.gpg -o /usr/share/keyrings/indi-repo.gpg
echo "deb [signed-by=/usr/share/keyrings/indi-repo.gpg] https://papaf76.github.io/indi-debian-repos trixie main" | sudo tee /etc/apt/sources.list.d/indi.list
sudo apt update
```

Install INDI with all the main drivers, or pick single drivers (for example `indi-asi`):

```bash
sudo apt install indi-full
```

Install PHD2 for guiding (cameras and mounts are reached through INDI; the
built-in proprietary camera SDKs are not included):

```bash
sudo apt install phd2
```

Later releases arrive through the usual `sudo apt update && sudo apt upgrade`.

## Firmware loading (Meade DSI, QHY, SBIG)

Some cameras get their firmware from the computer when plugged in. Debian's
`fxload` does this and stays untouched. Two changes are made to upstream:

- The Meade DSI rule is rewritten to the syntax Debian's `fxload` understands.
- Debian's `fxload` cannot load the FX3 chip of newer QHY cameras, so those rules
  use `indi-fxload` (libusb's program, in `/usr/lib/indi-fxload/`).

Replug the camera after installing or upgrading.

## One-time setup (repository maintainer)

1. **Settings → Pages → Build and deployment → Source: GitHub Actions**
2. Create a signing key on your own computer and store it as a repository secret:

       export GNUPGHOME=$(mktemp -d)
       gpg --batch --passphrase '' --quick-gen-key "indi-debian-repos" rsa4096 sign never
       gpg --armor --export-secret-keys "indi-debian-repos" | gh secret set APT_SIGNING_KEY -R <you>/indi-debian-repos

   Without `gh`, paste the exported key into
   **Settings → Secrets and variables → Actions → New repository secret**.
   Keep a backup of the key.
3. **Actions → Build and publish INDI packages → Run workflow**

## Notes

- A daily check rebuilds only when upstream publishes a new release.
- GitHub disables scheduled workflows in public repositories after 60 days
  without repository activity. Re-enable it from the Actions tab if that happens.
- Only the latest version is kept, to stay within the Pages 1 GB limit.
