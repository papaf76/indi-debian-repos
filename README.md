# indi-debian-repos

Builds Debian 13 (trixie) packages, amd64 and arm64, from the latest releases of
[indi](https://github.com/indilib/indi) and
[indi-3rdparty](https://github.com/indilib/indi-3rdparty), and serves them as an
APT repository on GitHub Pages. No upstream source is stored here.
Unofficial builds.

## One-time setup

1. **Settings → Pages → Build and deployment → Source: GitHub Actions**
2. Create a signing key on your own computer and store it as a repository secret:

       export GNUPGHOME=$(mktemp -d)
       gpg --batch --passphrase '' --quick-gen-key "indi-debian-repos" rsa4096 sign never
       gpg --armor --export-secret-keys "indi-debian-repos" | gh secret set APT_SIGNING_KEY -R <you>/indi-debian-repos

   Without `gh`, paste the exported key into
   **Settings → Secrets and variables → Actions → New repository secret**.
   Keep a backup of the key.
3. **Actions → Build and publish INDI packages → Run workflow**

The install commands are then shown at `https://<you>.github.io/indi-debian-repos/`.

## Notes

- A daily check rebuilds only when upstream publishes a new release.
- GitHub disables scheduled workflows in public repositories after 60 days
  without repository activity. Re-enable it from the Actions tab if that happens.
- Only the latest version is kept, to stay within the Pages 1 GB limit.
