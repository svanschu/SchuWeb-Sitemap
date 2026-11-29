#!/usr/bin/env bash
# Static checks for SchuWeb Sitemap (or a sibling plugin repo).
#
# Usage (from the repo root):
#   dev/qa.sh                  # all checks
#   dev/qa.sh lint             # php -l with PHP 8.1 ... 8.5
#   dev/qa.sh compat           # PHPCompatibility (phpcs), target PHP 8.1+
#   dev/qa.sh phpstan [5|6]    # PHPStan against Joomla 5 and/or 6 (default: both)
#   dev/qa.sh baseline [5|6]   # regenerate the PHPStan baseline(s)
#
# Locally everything runs in podman (image localhost/schuweb-qa:<php>, built on first use).
# With QA_NATIVE=1 the tools run directly with the PHP on PATH (used by GitHub Actions).
# PHPStan needs a Joomla tree: a pristine release is downloaded once to $QA_CACHE
# (default ~/.cache/schuweb-qa). Set JOOMLA5_PATH / JOOMLA6_PATH to use another tree.
set -euo pipefail

REPO="$(git rev-parse --show-toplevel)"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
QA_CACHE="${QA_CACHE:-$HOME/.cache/schuweb-qa}"
PHP_VERSIONS=(8.1 8.2 8.3 8.4 8.5)
TOOL_PHP=8.4
JOOMLA_MAJORS=(5 6)

cd "$REPO"

image() {
    local php="$1" img="localhost/schuweb-qa:$1"
    if ! podman image exists "$img"; then
        echo "Building $img ..." >&2
        podman build -q --build-arg PHP_VERSION="$php" -t "$img" "$HERE/qa" >/dev/null 2>"$QA_CACHE.build.log" \
            || { cat "$QA_CACHE.build.log" >&2; exit 1; }
    fi
    echo "$img"
}

# run <php-version> <extra podman args...> -- <command...>
run() {
    local php="$1"; shift
    local extra=() envs=()
    while [[ "$1" != "--" ]]; do
        # -e K=V also applies natively, every other option is podman only
        [[ "$1" == "-e" ]] && envs+=("$2")
        extra+=("$1"); shift
    done
    shift
    if [[ -n "${QA_NATIVE:-}" ]]; then
        env "${envs[@]}" "$@"
    else
        podman run --rm --userns=keep-id -v "$REPO:/work" -w /work "${extra[@]}" "$(image "$php")" "$@"
    fi
}

tools() {
    if [[ ! -x vendor/bin/phpstan ]]; then
        run "$TOOL_PHP" -- composer install --no-interaction --no-progress --quiet
    fi
}

# Print the path of a Joomla <major> tree, downloading the latest stable release if needed.
joomla() {
    local major="$1" var="JOOMLA${1}_PATH"
    if [[ -n "${!var:-}" ]]; then echo "${!var}"; return; fi

    local url version dir
    local auth=()
    # unauthenticated API calls are rate limited per IP, which hurts on shared CI runners
    [[ -n "${GITHUB_TOKEN:-}" ]] && auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
    url="$(curl -fsSL "${auth[@]}" "https://api.github.com/repos/joomla/joomla-cms/releases?per_page=50" \
        | php -r '$m = $argv[1];
            foreach (json_decode(stream_get_contents(STDIN), true) as $r) {
                if ($r["prerelease"] || !str_starts_with($r["tag_name"], "$m.")) continue;
                foreach ($r["assets"] as $a) {
                    if (str_ends_with($a["name"], "-Stable-Full_Package.zip")) { echo $a["browser_download_url"]; exit; }
                }
            }' "$major")"
    [[ -n "$url" ]] || { echo "No Joomla $major release found" >&2; exit 1; }
    version="$(basename "$(dirname "$url")")"
    dir="$QA_CACHE/joomla-$version"
    if [[ ! -f "$dir/libraries/src/Version.php" ]]; then
        echo "Downloading Joomla $version ..." >&2
        mkdir -p "$dir"
        curl -fsSL -o "$dir.zip" "$url"
        unzip -q -o "$dir.zip" -d "$dir"
        rm "$dir.zip"
    fi
    echo "$dir"
}

do_lint() {
    local versions=("${PHP_VERSIONS[@]}") rc=0
    [[ -n "${QA_NATIVE:-}" ]] && versions=(native)
    for php in "${versions[@]}"; do
        echo "== php -l ($php)"
        # tmpl files and scripts too: everything that ends up in the package
        run "${php/native/$TOOL_PHP}" -- sh -c \
            'find src -name "*.php" -print0 | xargs -0 -n1 -P4 php -l | grep -v "^No syntax errors"; exit 0' \
            | tee /dev/stderr | grep -q . && rc=1
    done
    return $rc
}

do_compat() {
    tools
    echo "== PHPCompatibility"
    run "$TOOL_PHP" -- vendor/bin/phpcs -q
}

phpstan_for() {
    local major="$1"; shift
    local jpath mount=() jvar
    jpath="$(joomla "$major")"
    if [[ -n "${QA_NATIVE:-}" ]]; then
        jvar="$jpath"
    else
        mount=(-v "$jpath:/joomla:ro")
        jvar=/joomla
    fi
    run "$TOOL_PHP" "${mount[@]}" -e JOOMLA_PATH="$jvar" -e PHPSTAN_TMP="/tmp/phpstan-j$major" -- \
        vendor/bin/phpstan analyse -c "dev/qa/phpstan-j$major.neon" --no-progress --memory-limit=1G "$@"
}

do_phpstan() {
    tools
    local majors=("${@:-${JOOMLA_MAJORS[@]}}") rc=0
    for m in "${majors[@]}"; do
        echo "== PHPStan (Joomla $m)"
        phpstan_for "$m" || rc=1
    done
    return $rc
}

do_baseline() {
    tools
    local majors=("${@:-${JOOMLA_MAJORS[@]}}")
    for m in "${majors[@]}"; do
        echo "== PHPStan baseline (Joomla $m)"
        phpstan_for "$m" --generate-baseline "dev/qa/phpstan-baseline-j$m.neon" --allow-empty-baseline
    done
}

cmd="${1:-all}"; shift || true
case "$cmd" in
    lint)     do_lint ;;
    compat)   do_compat ;;
    phpstan)  do_phpstan "$@" ;;
    baseline) do_baseline "$@" ;;
    all)
        rc=0
        do_lint || rc=1
        do_compat || rc=1
        do_phpstan || rc=1
        exit $rc ;;
    *) sed -n '2,15p' "$0"; exit 1 ;;
esac
