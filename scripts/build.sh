#!/usr/bin/env bash
# Build INDI core, 3rd-party libs and 3rd-party drivers inside a Debian container.
# Usage: INDI_TAG=vX THIRDPARTY_TAG=vY scripts/build.sh <output-dir>
# Runs as root and installs packages: use only in a throwaway container.
set -euo pipefail
: "${INDI_TAG:?}" "${THIRDPARTY_TAG:?}"
OUT=$(realpath -m "${1:?output dir}")
CODENAME=$(. /etc/os-release && echo "$VERSION_CODENAME")
WORK=$(mktemp -d)
mkdir -p "$OUT"
export DEBIAN_FRONTEND=noninteractive
export DEB_BUILD_OPTIONS="parallel=$(nproc) nocheck"

apt-get update
apt-get install -y --no-install-recommends \
    build-essential git ca-certificates fakeroot

# build_package <source-dir> <version> [extra build deps...]
build_package() {
    local src=$1 version=$2; shift 2
    cd "$src"
    local name
    name=$(sed -n 's/^Source: *//p' debian/control)
    printf '%s (%s) %s; urgency=medium\n\n  * Automated build of the upstream release.\n\n -- INDI auto builder <noreply@users.noreply.github.com>  %s\n' \
        "$name" "$version" "$CODENAME" "$(date -R)" > debian/changelog
    apt-get build-dep -y --no-install-recommends ./
    if [ $# -gt 0 ]; then apt-get install -y --no-install-recommends "$@"; fi
    dpkg-buildpackage -b -uc -us
    cd "$WORK"
}

# Move the built packages to $OUT (debug symbols are dropped to save space).
collect() {
    find "$WORK" -maxdepth 2 -name '*-dbgsym_*' -delete
    find "$WORK" -maxdepth 2 -name '*.deb' -exec mv -t "$OUT" {} +
}

clone() {
    git clone --depth 1 --branch "$2" "https://github.com/indilib/$1.git" "$3"
}

cd "$WORK"

# 1. INDI core
clone indi "$INDI_TAG" core/indi
build_package "$WORK/core/indi" "${INDI_TAG#v}-1~${CODENAME}1"
collect
apt-get install -y "$OUT"/*.deb

# 2. 3rd-party libraries (vendor SDKs), then 3. drivers that link against them
clone indi-3rdparty "$THIRDPARTY_TAG" 3rdparty-src
for part in libs drivers; do
    dir="$WORK/$part/src"
    mkdir -p "$WORK/$part"
    cp -a 3rdparty-src "$dir"
    mv "$dir/debian" "$dir/debian.upstream"
    cp -a "$dir/debian.upstream/indi-3rdparty-$part" "$dir/debian"
    extra=()
    if [ "$part" = drivers ]; then
        # Optional drivers are silently skipped by CMake without these.
        extra=(libavcodec-dev libavdevice-dev libavformat-dev libavutil-dev
               libswscale-dev libgpiod-dev libnutclient-dev)
    fi
    build_package "$dir" "${THIRDPARTY_TAG#v}-1~${CODENAME}1" "${extra[@]}"
    collect
    apt-get install -y "$OUT"/*.deb
done

# 4. indi-all: an empty meta package that pulls in everything built above
core="${INDI_TAG#v}-1~${CODENAME}1"
third="${THIRDPARTY_TAG#v}-1~${CODENAME}1"
mkdir -p "$WORK/indi-all/DEBIAN"
cat > "$WORK/indi-all/DEBIAN/control" <<CONTROL
Package: indi-all
Version: $core
Architecture: all
Maintainer: INDI auto builder <noreply@users.noreply.github.com>
Section: science
Priority: optional
Depends: indi-bin (= $core), libindi1 (= $core), libindi-data (= $core), libindi-dev (= $core), indi-3rdparty-libs (= $third), indi-3rdparty-drivers (= $third)
Description: everything from INDI and INDI 3rd party (meta package)
 Installs the INDI server, core drivers, development files and all the
 third-party libraries and drivers built by this repository.
CONTROL
dpkg-deb --root-owner-group --build "$WORK/indi-all" "$OUT/indi-all_${core}_all.deb"
apt-get install -y "$OUT"/indi-all_*.deb

ls -lh "$OUT"
