#!/usr/bin/env bash
# Static checks for SchuWeb Sitemap (or a sibling plugin repo).
#
# Usage (from the repo root; in a plugin repo: ../SchuWeb-Sitemap/dev/qa.sh ...):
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
#
# Plugin repo: the tools and the shared settings of the core repo are used. The plugin's qa/phpstan.neon lists
# the folders of its component (%env.EXT_PATH%/...), read from a Joomla tree that has the component installed:
# the dev web roots ~/container/sitemap-dev/j<major>/html (EXT5_PATH / EXT6_PATH to override). A Joomla
# version without the component is skipped with a note. Baselines: qa/phpstan-baseline-j<major>.neon.
set -euo pipefail

REPO="$(git rev-parse --show-toplevel)"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CORE="$(cd "$HERE/.." && pwd)"
PLUGIN=0
[[ "$REPO" != "$CORE" ]] && PLUGIN=1
# where the core repo is seen by the tools (container: mounted at /core in plugin mode)
if [[ -n "${QA_NATIVE:-}" ]]; then C="$CORE"; elif [[ $PLUGIN -eq 1 ]]; then C=/core; else C=/work; fi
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
        local core=()
        [[ $PLUGIN -eq 1 ]] && core=(-v "$CORE:/core:ro")
        podman run --rm --userns=keep-id -v "$REPO:/work" "${core[@]}" -w /work "${extra[@]}" "$(image "$php")" "$@"
    fi
}

tools() {
    if [[ ! -x "$CORE/vendor/bin/phpstan" ]]; then
        (cd "$CORE" && PLUGIN=0 C=/work REPO="$CORE" run "$TOOL_PHP" -- composer install --no-interaction --no-progress --quiet)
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
    if [[ $PLUGIN -eq 1 ]]; then
        # files on the command line replace the <file> of the ruleset
        run "$TOOL_PHP" -- "$C/vendor/bin/phpcs" -q --standard="$C/phpcs.xml.dist" src
    else
        run "$TOOL_PHP" -- vendor/bin/phpcs -q
    fi
}

# plugin_config <major> <dir>: writes <dir>/j<major>.neon for a plugin repo, prints the EXT path or fails
plugin_config() {
    local major="$1" dir="$2" var="EXT${1}_PATH" ext p R
    ext="${!var:-$HOME/container/sitemap-dev/j$major/html}"
    for p in $(grep -oE '%env\.EXT_PATH%[^ ]*' qa/phpstan.neon 2>/dev/null | sed 's/%env\.EXT_PATH%//'); do
        [[ -d "$ext$p" ]] || { echo "  skipped: $ext$p doesn't exist (component not installed for Joomla $major)" >&2; return 1; }
    done
    if [[ -n "${QA_NATIVE:-}" ]]; then R="$REPO"; else R=/work; fi
    {
        echo "includes:"
        echo "    - $C/phpstan.neon.dist"
        [[ -f qa/phpstan.neon ]] && echo "    - $R/qa/phpstan.neon"
        [[ -f "qa/phpstan-baseline-j$major.neon" ]] && echo "    - $R/qa/phpstan-baseline-j$major.neon"
        echo "parameters:"
        echo "    scanDirectories:"
        echo "        - $C/src"
    } > "$dir/j$major.neon"
    echo "$ext"
}

phpstan_for() {
    local major="$1"; shift
    local jpath mount=() jvar cfg="dev/qa/phpstan-j$major.neon" gen ext evar=() args=()
    jpath="$(joomla "$major")"
    if [[ -n "${QA_NATIVE:-}" ]]; then
        jvar="$jpath"
    else
        mount=(-v "$jpath:/joomla:ro")
        jvar=/joomla
    fi
    if [[ $PLUGIN -eq 1 ]]; then
        gen="$(mktemp -d)"
        ext="$(plugin_config "$major" "$gen")" || { rm -rf "$gen"; return 0; }
        if [[ -n "${QA_NATIVE:-}" ]]; then
            cfg="$gen/j$major.neon"; evar=(-e EXT_PATH="$ext")
        else
            mount+=(-v "$gen:/qa-gen:ro" -v "$ext:/ext:ro"); cfg="/qa-gen/j$major.neon"; evar=(-e EXT_PATH=/ext)
        fi
        args=(src)  # paths on the command line replace the core's paths
    fi
    run "$TOOL_PHP" "${mount[@]}" "${evar[@]}" -e JOOMLA_PATH="$jvar" -e PHPSTAN_TMP="/tmp/phpstan-j$major" -- \
        "$C/vendor/bin/phpstan" analyse -c "$cfg" --no-progress --memory-limit=1G "$@" "${args[@]}"
    local rc=$?
    [[ -z "${gen:-}" ]] || rm -rf "$gen"
    return $rc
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
        if [[ $PLUGIN -eq 1 ]]; then
            phpstan_for "$m" --generate-baseline "qa/phpstan-baseline-j$m.neon" --allow-empty-baseline
        else
            phpstan_for "$m" --generate-baseline "dev/qa/phpstan-baseline-j$m.neon" --allow-empty-baseline
        fi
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
