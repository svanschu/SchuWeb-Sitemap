#!/usr/bin/env bash
# All pre-release checks of the core package in one run (see CLAUDE.md "Build & release").
#
# Usage (from the repo root): dev/release-check.sh [-k] X.Y.Z
#   -k   keep the test zip in ~/Git/packages/SchuWeb_Sitemap
#
# Steps, it stops at the first failing one:
#   1. dev/qa.sh                      static checks (no stack needed)
#   2. dev/test.sh                    integration test J5 + J6 on the dev stack (started if needed)
#   3. dev/build.sh X.Y.Z-test1       test package (higher than the last release, Joomla refuses a downgrade)
#   4. switches to ~/container/sitemap-install-test (same ports as the dev stack) and runs
#      dev/install-test.sh            fresh install + update from the last release, J4/J5/J6
#   5. JED checker (~/container/jed-checker) on the test package; errors fail, warnings are printed
#   6. stops the install-test stack and the JED checker, starts the dev stack again (if it ran before),
#      deletes the test zip
# The source isn't changed: __BUMP_VERSION__, changelog.xml and update.xml stay as they are.
set -euo pipefail

REPO="$(git rev-parse --show-toplevel)"
PKG="$HOME/Git/packages/SchuWeb_Sitemap"
DEV="$HOME/container/sitemap-dev"
INST="$HOME/container/sitemap-install-test"
JED="$HOME/container/jed-checker"
KEEP=0

while getopts "k" o; do
    case $o in
        k) KEEP=1 ;;
        *) sed -n '2,17p' "$0"; exit 2 ;;
    esac
done
shift $((OPTIND - 1))
[[ $# -eq 1 && "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { sed -n '2,17p' "$0"; exit 2; }
VER="$1-test1"
cd "$REPO"

running() { podman ps --format '{{.Names}}' | grep -q "^$1_php-j5_1\$"; }
compose() { (cd "$1" && podman-compose "${@:2}" > /dev/null 2>&1); }
wait_web() {  # wait_web <site url>: until the backend login answers with 200 (web + DB up), up to 90 s
    local i
    for i in $(seq 90); do curl -sf -o /dev/null -m 2 "$1/administrator/index.php" && return 0; sleep 1; done
    echo "not reachable: $1"; return 1
}
step() { echo; echo "##### $*"; }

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
dev/qa.sh

step "2. integration test (dev stack)"
compose "$INST" stop || true
compose "$DEV" up -d
wait_web http://localhost:43010 && wait_web http://localhost:43020
dev/test.sh

step "3. test package $VER"
dev/build.sh "$VER" | grep -E 'WARNING|ALL OK|Error' || true
zip="$(ls -t "$PKG"/pkg_schuweb_sitemap_"$VER"_*.zip | sed -n 1p)"
[[ -f "$zip" ]] || { echo "build failed, no zip"; exit 1; }
echo "$zip"

step "4. install and update test"
compose "$DEV" stop
compose "$INST" up -d
wait_web http://localhost:43000 && wait_web http://localhost:43010 && wait_web http://localhost:43020
dev/install-test.sh "$zip"

step "5. JED checker"
compose "$JED" up -d
wait_web http://localhost:43100
"$JED/check.sh" "$zip"

echo; echo "ALL RELEASE CHECKS PASSED for $1"
