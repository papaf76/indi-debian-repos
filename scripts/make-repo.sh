#!/usr/bin/env bash
# Turn a directory of .deb files into a signed APT repository.
# Usage: scripts/make-repo.sh <deb-dir> <site-dir> <base-url>
# The signing key must already be in the GPG keyring.
set -euo pipefail
DEBS=$(realpath "$1"); SITE=$(realpath -m "$2"); URL=$3
SUITE=trixie

mkdir -p "$SITE/pool/main"
cp "$DEBS"/*.deb "$SITE/pool/main/"
cd "$SITE"
for arch in amd64 arm64; do
    dir=dists/$SUITE/main/binary-$arch
    mkdir -p "$dir"
    apt-ftparchive --arch "$arch" packages pool/main > "$dir/Packages"
    test -s "$dir/Packages"
    gzip -9kf "$dir/Packages"
done
apt-ftparchive \
    -o APT::FTPArchive::Release::Origin=indi-debian-repos \
    -o APT::FTPArchive::Release::Label=indi-debian-repos \
    -o APT::FTPArchive::Release::Suite=$SUITE \
    -o APT::FTPArchive::Release::Codename=$SUITE \
    -o APT::FTPArchive::Release::Components=main \
    -o "APT::FTPArchive::Release::Architectures=amd64 arm64" \
    release "dists/$SUITE" > Release.tmp
mv Release.tmp "dists/$SUITE/Release"
gpg --batch --yes --clearsign -o "dists/$SUITE/InRelease" "dists/$SUITE/Release"
gpg --batch --yes -abs -o "dists/$SUITE/Release.gpg" "dists/$SUITE/Release"
gpg --batch --export > indi-repo.gpg

cat > index.html <<HTML
<!doctype html><meta charset="utf-8"><title>INDI packages for Debian 13</title>
<h1>INDI packages for Debian 13 (amd64, arm64)</h1>
<p>Unofficial builds of the upstream indilib releases.</p>
<pre>
sudo curl -fsSL $URL/indi-repo.gpg -o /usr/share/keyrings/indi-repo.gpg
echo "deb [signed-by=/usr/share/keyrings/indi-repo.gpg] $URL $SUITE main" | sudo tee /etc/apt/sources.list.d/indi.list
sudo apt update
sudo apt install indi-bin indi-3rdparty-libs indi-3rdparty-drivers
</pre>
HTML
