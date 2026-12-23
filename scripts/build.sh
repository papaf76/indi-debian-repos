#!/usr/bin/env bash
# Build INDI core and one package per 3rd-party library/driver (the same layout as
# the upstream Ubuntu PPA, including the indi-full meta package) in a Debian container.
# Also builds PHD2 against these INDI packages.
# Usage: INDI_TAG=vX THIRDPARTY_TAG=vY PHD2_TAG=vZ scripts/build.sh <output-dir>
# Runs as root and installs packages: use only in a throwaway container.
set -euo pipefail
: "${INDI_TAG:?}" "${THIRDPARTY_TAG:?}" "${PHD2_TAG:?}"
OUT=$(realpath -m "${1:?output dir}")
CODENAME=$(. /etc/os-release && echo "$VERSION_CODENAME")
WORK=$(mktemp -d)
mkdir -p "$OUT"
export DEBIAN_FRONTEND=noninteractive
export DEB_BUILD_OPTIONS="parallel=$(nproc) nocheck"

apt-get update
apt-get install -y --no-install-recommends \
    build-essential git ca-certificates fakeroot apt-utils

# install_build_deps <source-dir>
install_build_deps() {
    (cd "$1" && apt-get build-dep -y --no-remove --no-install-recommends ./)
}

clone() {
    git clone --depth 1 --branch "$2" "https://github.com/indilib/$1.git" "$3"
}

cd "$WORK"

# 1. INDI core
clone indi "$INDI_TAG" core/indi
cd core/indi
printf 'libindi (%s) %s; urgency=medium\n\n  * Automated build of the upstream release.\n\n -- INDI auto builder <noreply@users.noreply.github.com>  %s\n' \
    "${INDI_TAG#v}-1~${CODENAME}1" "$CODENAME" "$(date -R)" > debian/changelog
install_build_deps .
dpkg-buildpackage -b -uc -us
cd "$WORK"
find core -maxdepth 1 -name '*-dbgsym_*' -delete
find core -maxdepth 1 -name '*.deb' -exec mv -t "$OUT" {} +
apt-get install -y "$OUT"/*.deb

# PHD2, using upstream's own debian/ directory. The INDI suffix makes a rebuild
# against a newer INDI show up as an upgrade.
git clone --depth 1 --branch "$PHD2_TAG" https://github.com/OpenPHDGuiding/phd2.git phd2/src
cd phd2/src
printf 'phd2 (%s) %s; urgency=medium\n\n  * Automated build of the upstream release.\n\n -- INDI auto builder <noreply@users.noreply.github.com>  %s\n' \
    "${PHD2_TAG#v}-1+indi${INDI_TAG#v}~${CODENAME}1" "$CODENAME" "$(date -R)" > debian/changelog
rm -rf debian/source
install_build_deps .
dpkg-buildpackage -b -uc -us
cd "$WORK"
find phd2 -maxdepth 1 -name '*.deb' ! -name '*-dbgsym_*' -exec mv -t "$OUT" {} +

# 2. 3rd party: one source package per directory in upstream's debian/
clone indi-3rdparty "$THIRDPARTY_TAG" 3rdparty
SRC="$WORK/3rdparty"
ARCH=$(dpkg --print-architecture)
# Left out: the all-in-one bundles, a fork of the system libgphoto2, large data
# downloads, helpers that are not INDI drivers, and the AHP libraries (no source
# upstream; Debian's own packages are used instead).
SKIP=" indi-3rdparty-libs indi-3rdparty-drivers libgphoto2 astrometry-data qtkeychain obsolete libahp-gt libahp-xc "

pending=()
# Libraries first, so that drivers find them.
for d in "$SRC"/debian/lib*/ "$SRC"/debian/indi*/; do
    pkg=$(basename "$d")
    [[ $SKIP == *" $pkg "* ]] && continue
    [ -f "$d/control" ] || continue
    archs=" $(sed -n 's/^Architecture: *//p' "$d/control" | head -1) "
    [[ $archs == *" any "* || $archs == *" all "* || $archs == *" $ARCH "* ]] || continue
    pending+=("$pkg")
done

# Same directory layout as upstream's make_deb_pkgs script.
prepare() {
    local pkg=$1 dir="$WORK/pkg/$1/src"
    mkdir -p "$dir"
    cp -a "$SRC/debian/$pkg" "$dir/debian"
    cp -a "$SRC/cmake_modules" "$dir/"
    if [ -d "$SRC/$pkg" ]; then
        cp -a "$SRC/$pkg" "$dir/"
        cp -a "$SRC/cmake_modules" "$dir/$pkg/"
    fi
    rm -rf "$dir/debian/source"
    # Debian 13 keeps firmware under /usr/lib, older .install files say /lib.
    local f
    for f in "$dir"/debian/*.install; do
        if [ -f "$f" ]; then sed -i 's|^/\?lib/firmware|usr/lib/firmware|' "$f"; fi
    done
    # Both FLI libraries ship the same udev rule; only one package may own it.
    if [ "$pkg" = libfli ]; then sed -i '/udev/d' "$dir/debian/libflipro2.install"; fi
    # A release suffix makes every upstream release an upgrade, even for
    # drivers whose own version number did not change.
    local version
    version=$(dpkg-parsechangelog -l "$dir/debian/changelog" -S Version)
    sed -i "1s/([^)]*)/(${version}+indi${THIRDPARTY_TAG#v}~${CODENAME}1)/" "$dir/debian/changelog"
}

failed=()
declare -A waiting   # library package -> built .deb files not yet installed

# Install built libraries, retrying those that waited for another library.
install_waiting() {
    local pkg again=1
    while [ "$again" = 1 ]; do
        again=0
        for pkg in "${!waiting[@]}"; do
            # shellcheck disable=SC2086  # a list of file names without spaces
            if apt-get install -y ${waiting[$pkg]} > "$WORK/pkg/$pkg/install.log" 2>&1; then
                unset "waiting[$pkg]"
                again=1
                progress=1
            else
                apt-get -f install -y > /dev/null    # leave apt usable
            fi
        done
    done
}

while [ ${#pending[@]} -gt 0 ]; do
    deferred=()
    progress=0
    for pkg in "${pending[@]}"; do
        dir="$WORK/pkg/$pkg/src"
        [ -d "$dir" ] || prepare "$pkg"
        if ! install_build_deps "$dir" > "$WORK/pkg/$pkg/deps.log" 2>&1; then
            deferred+=("$pkg")   # may depend on a package not built yet
            continue
        fi
        progress=1
        echo "::group::Build $pkg"
        if (cd "$dir" && dpkg-buildpackage -b -uc -us) > "$WORK/pkg/$pkg/build.log" 2>&1; then
            find "$WORK/pkg/$pkg" -maxdepth 1 -name '*-dbgsym_*' -delete
            if [[ $pkg == lib* ]]; then
                # Installed below: a library may need one that is not built yet.
                for f in "$WORK/pkg/$pkg"/*.deb; do
                    waiting[$pkg]+="$OUT/$(basename "$f") "
                done
            fi
            find "$WORK/pkg/$pkg" -maxdepth 1 -name '*.deb' -exec mv -t "$OUT" {} +
        else
            tail -n 60 "$WORK/pkg/$pkg/build.log"
            failed+=("$pkg (build: $(grep -m1 -E 'error:|Error [0-9]|dpkg-buildpackage: error' "$WORK/pkg/$pkg/build.log" | cut -c1-200))")
        fi
        echo "::endgroup::"
        rm -rf "$dir"
        install_waiting
    done
    if [ "$progress" = 0 ]; then
        for pkg in "${deferred[@]}"; do
            failed+=("$pkg (dependencies: $(grep -E 'Depends:|^E:' "$WORK/pkg/$pkg/deps.log" | head -2 | tr -s ' \n' ' ' | cut -c1-200))")
        done
        break
    fi
    pending=("${deferred[@]}")
done

for pkg in "${!waiting[@]}"; do
    failed+=("$pkg (install: $(grep -E 'trying to overwrite|Depends:|^E:|^dpkg: error' "$WORK/pkg/$pkg/install.log" | head -3 | tr -s ' \n' ' ' | cut -c1-250))")
done

if [ ${#failed[@]} -gt 0 ]; then
    echo "::warning title=Packages not built on $ARCH::$(printf '%s; ' "${failed[@]}")"
fi

# 3. indi-full and phd2 must install from what was built, or nothing gets published.
(cd "$OUT" && apt-ftparchive packages . > "$WORK/Packages")
mkdir -p "$WORK/local" && cp "$WORK/Packages" "$WORK/local/"
cp "$OUT"/*.deb "$WORK/local/"
echo "deb [trusted=yes] file://$WORK/local ./" > /etc/apt/sources.list.d/local.list
chmod -R a+rX "$WORK"
apt-get update
if ! apt-get install -y indi-full phd2 > "$WORK/full.log" 2>&1; then
    cat "$WORK/full.log"
    echo "::error title=indi-full or phd2 does not install on $ARCH::$(grep -E 'Depends:|^E:' "$WORK/full.log" | tr -s ' \n' ' ' | cut -c1-900)"
    exit 1
fi

ls -lh "$OUT"
