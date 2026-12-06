#!/usr/bin/env bash
# All pre-release checks of the core package or of a plugin repo in one run (see CLAUDE.md "Build & release").
#
# Usage (from the repo root):
#   dev/release-check.sh [-k] X.Y.Z                                  # core
#   ../SchuWeb-Sitemap/dev/release-check.sh [-k] [-c <core zip>] X.Y.Z  # plugin repo
#   -k   keep the test zip in ~/Git/packages/SchuWeb_Sitemap
#   -c   core package the plugin is installed on (default: the zip of the last core release). In a release of
#        core + plugins this is the new core zip.
#
# Steps, it stops at the first failing one:
#   1. static checks: dev/qa.sh (php -l, PHPCompatibility, PHPStan; a plugin repo uses its qa/ config)
#   2. dev/test.sh: integration test J5 + J6 on the dev stack (started if needed); for a plugin repo it checks that
#      the core output is unchanged with the plugin's working tree linked into the dev sites, then runs the
#      plugin's own test (dev/test.sh -p, J4/J5/J6) if it has tests/integration/test.conf
#   3. test build X.Y.Z-test1 (higher than the last release, Joomla refuses a downgrade)
#   4. switches to ~/container/sitemap-install-test (same ports as the dev stack) and runs dev/install-test.sh:
#      core:   fresh install + update from the last release, J4/J5/J6
#      plugin: -b <core zip> <test zip> <zip of the plugin's last release>; the install-test sites don't have the
#              plugin's component, so this checks install, update and that the plugin doesn't break the core
#   5. JED checker (~/container/jed-checker) on the test zip; errors fail, warnings are printed
#   6. stops the install-test stack and the JED checker, starts the dev stack again (if it ran before),
#      deletes the test zip
# The source isn't changed: __BUMP_VERSION__, changelog.xml and update.xml stay as they are.
set -euo pipefail

REPO="$(git rev-parse --show-toplevel)"
CORE="$(cd "$(dirname "$0")/.." && pwd)"
PKG="$HOME/Git/packages/SchuWeb_Sitemap"
RELEASES="$HOME/Dokumente/SchuWebExt/releases"  # all released zips, one folder per project
DEV="$HOME/container/sitemap-dev"
INST="$HOME/container/sitemap-install-test"
JED="$HOME/container/jed-checker"
KEEP=0 CORE_ZIP=""

usage() { sed -n '2,23p' "$0"; exit 2; }
while getopts "kc:" o; do
    case $o in
        k) KEEP=1 ;;
        c) CORE_ZIP="$(realpath "$OPTARG")" ;;
        *) usage ;;
    esac
done
shift $((OPTIND - 1))
[[ $# -eq 1 && "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || usage
VER="$1-test1"
cd "$REPO"

if [[ -f src/pkg_schuweb_sitemap.xml ]]; then
    MODE=core PREFIX=pkg_schuweb_sitemap
else
    MODE=plugin
    element="$(find src -mindepth 1 -maxdepth 1 -type d -printf '%f\n')"
    [[ $(wc -w <<< "$element") -eq 1 ]] || { echo "expected one plugin folder in src/, found: $element"; exit 2; }
    PREFIX="plg_$element"
fi
echo "$MODE release check $1 in $REPO"

running() { podman ps --format '{{.Names}}' | grep -q "^$1_php-j5_1\$"; }
compose() { (cd "$1" && podman-compose "${@:2}" > /dev/null 2>&1); }
wait_web() {  # wait_web <site url>: until the backend login answers with 200 (web + DB up), up to 90 s
    local i
    for i in $(seq 90); do curl -sf -o /dev/null -m 2 "$1/administrator/index.php" && return 0; sleep 1; done
    echo "not reachable: $1"; return 1
}
step() { echo; echo "##### $*"; }
# release_zip <repo> <zip prefix>: path of the zip of the repo's last release
# (~/Dokumente/SchuWebExt/releases, ~/Git/packages, else the GitHub release asset)
release_zip() {
    local repo=$1 prefix=$2 tag z slug
    tag="$(git -C "$repo" describe --tags --abbrev=0)"
    z="$(find "$RELEASES" "$PKG" -maxdepth 3 -name "${prefix}_${tag}_*.zip" 2>/dev/null | sed -n 1p || true)"
    if [[ -z "$z" ]]; then
        slug="$(git -C "$repo" remote get-url origin | sed -E 's#(git@github.com:|https://github.com/)##; s#\.git$##')"
        gh release download "$tag" -R "$slug" -p "${prefix}_${tag}_*.zip" -D "$PKG" --skip-existing >&2 || true
        z="$(ls -t "$PKG/${prefix}_${tag}_"*.zip 2>/dev/null | sed -n 1p || true)"
    fi
    [[ -n "$z" ]] || { echo "no zip of the last release $tag of $(basename "$repo") found" >&2; return 1; }
    echo "$z"
}

# zips for the install test (before anything is started)
if [[ $MODE == plugin ]]; then
    [[ -n "$CORE_ZIP" ]] || CORE_ZIP="$(release_zip "$CORE" pkg_schuweb_sitemap)"
    OLD_ZIP="$(release_zip "$REPO" "$PREFIX")"
    echo "core: $(basename "$CORE_ZIP"), old plugin: $(basename "$OLD_ZIP")"
fi

dev_before=0
running sitemap-dev && dev_before=1
zip=""
cleanup() {
    step "cleanup"
    compose "$JED" stop || true
    compose "$INST" stop || true
    if [[ $dev_before -eq 1 ]]; then compose "$DEV" up -d && echo "dev stack started again"; fi
    if [[ -n "$zip" && $KEEP -eq 0 ]]; then rm -f "$zip"; echo "test zip deleted"; fi
}
trap cleanup EXIT

step "1. static checks"
"$CORE/dev/qa.sh"

step "2. integration test (dev stack)"
compose "$INST" stop || true
compose "$DEV" up -d
wait_web http://localhost:43010 && wait_web http://localhost:43020
(cd "$CORE" && dev/test.sh)
if [[ $MODE == plugin && -f tests/integration/test.conf ]]; then
    wait_web http://localhost:43000
    "$CORE/dev/test.sh" -p "$REPO"
fi

step "3. test build $VER"
"$CORE/dev/build.sh" "$VER" | grep -E 'WARNING|ALL OK|Error' || true
zip="$(ls -t "$PKG/${PREFIX}_${VER}_"*.zip 2>/dev/null | sed -n 1p || true)"
[[ -f "$zip" ]] || { echo "build failed, no zip"; exit 1; }
echo "$zip"

step "4. install and update test"
compose "$DEV" stop
compose "$INST" up -d
wait_web http://localhost:43000 && wait_web http://localhost:43010 && wait_web http://localhost:43020
if [[ $MODE == core ]]; then
    "$CORE/dev/install-test.sh" "$zip"
else
    "$CORE/dev/install-test.sh" -b "$CORE_ZIP" "$zip" "$OLD_ZIP"
fi

step "5. JED checker"
compose "$JED" up -d
wait_web http://localhost:43100
"$JED/check.sh" "$zip"

echo; echo "ALL RELEASE CHECKS PASSED for $(basename "$REPO") $1"
