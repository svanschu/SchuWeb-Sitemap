#!/usr/bin/env bash
# Integration test of SchuWeb Sitemap against a running Joomla site (by default the dev containers).
#
# Usage (from the repo root):
#   dev/test.sh                 # all running dev sites (J5, J6)
#   dev/test.sh -v 6            # only J6
#   dev/test.sh -a              # accept: write the current output as the new expected files
#   dev/test.sh -k              # keep the test data in the database afterwards (for a look in the browser)
#   dev/test.sh -c              # only remove the test data
#   dev/test.sh -p <plugin repo>  # test of a sitemap plugin (see below)
#
# What it does per site:
#   1. applies tests/integration/fixture.sql: menu 'swtest', articles, feeds, sitemaps 9000/9001,
#      scheduler tasks 9000/9001 and a temporary super user with a random password
#   2. writes the XML files twice and checks each round:
#        webcron: runs the tasks as a guest, like the scheduler does
#        backend: logs in as the super user and uses the toolbar tasks (sitemaps.createxml*);
#                 the result must be the same, an admin must not get restricted items into the files
#   3. reads the HTML sitemaps as a guest and as the logged-in super user (it may see more),
#      and the page heading with another page's menu item (9000) and with the sitemap's own one (9001)
#   4. checks: PHP messages, task result, well-formed XML, no duplicate / non-absolute URLs,
#      no new WARNING/ERROR lines in the Joomla logs (if the web root is readable)
#   5. compares the normalised XML files and HTML sitemaps with tests/integration/expected/
#      (one expectation for all Joomla versions: a difference between them is a finding as well)
#   6. removes the test data again
#
# Plugin test (-p): the plugin repo has tests/integration/ with fixture.sql, cleanup.sql, test.conf and expected/.
#   test.conf (bash) sets REQUIRES (component element, the site is skipped without it), TASKS, SITEMAPS and
#   SITEMAP_FILES like below; ids 9100-9199. The core fixture is applied too (super user, webcron), but only the
#   plugin's sitemaps are checked and compared, with expected/ (expected-j<N>/<file> wins for that Joomla version,
#   expected[-j<N>]/<round>/<file> for one round, webcron or backend). Every override is a known difference: say why
#   in a README.md in expected[-j<N>]/.
#   A difference that depends on the installed component version, not on Joomla: test.conf sets VARIANT_SQL, a query
#   (#__ allowed) that returns the variant name, e.g. ig6. Then expected-<variant>/[<round>/]<file> wins over expected/,
#   expected-j<N>/ still wins over both. -a writes into expected-<variant>/ if that folder exists.
#   Files: tests/integration/webroot/ is copied into the web root before the fixture is applied (e.g. images);
#   test.conf lists in WEBROOT_CLEAN the paths (relative to the web root) that are removed again, also files the
#   component creates from them. Needs the web root on the host (TEST_WEBROOT).
#   The plugin's fixture creates its own component content in its id range, its cleanup.sql removes all of it
#   again (hand-made test data on the dev sites isn't touched).
#
# Site settings (defaults = ~/container/sitemap-dev, see CLAUDE.md) can be overridden per run:
#   TEST_WEB=http://... TEST_DBHOST=... TEST_DBPORT=... TEST_DBUSER=... TEST_DBPASS=... TEST_DBNAME=...
#   TEST_WEBROOT=<path or empty>
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"  # the core repo, also when run from a plugin repo
T="$REPO/tests/integration"
VERSIONS="" ACCEPT=0 KEEP=0 CLEAN_ONLY=0 PLUGIN=""

# scheduler tasks of fixture.sql, the sitemaps and the files each one has
TASKS=(9000 9001 9002)
SITEMAPS=(9000 9001 9002)
declare -A SITEMAP_FILES=([9000]="swtest.xml swtest_images.xml swtest_news.xml" [9001]="swtest-dedup.xml"
    [9002]="swtest-large.xml swtest-large_news.xml swtest-large_news_1.xml swtest-large_news_2.xml")
# toolbar task of the backend per file type
declare -A TOOLBAR_TASK=([xml]=createxml [_images.xml]=createxmlimages [_news.xml]=createxmlnews)
ADMIN_USER=swtest-admin

# PHP messages of third party code we can't fix (Zoo deprecations, Joomla's InputFilter on PHP 8.x)
KNOWN='com_zoo|InputFilter\.php'

while getopts "v:akcp:" o; do
    case $o in
        v) VERSIONS=$OPTARG ;;
        a) ACCEPT=1 ;;
        k) KEEP=1 ;;
        c) CLEAN_ONLY=1 ;;
        p) PLUGIN="$(cd "$OPTARG" && pwd)" ;;
        *) sed -n '2,34p' "$0"; exit 2 ;;
    esac
done

# fixture sets: the core one always, the plugin's on top with -p
FIX_CLEAN=("$T/cleanup.sql") FIX_APPLY=("$T/fixture.sql") EXP="$T/expected" REQUIRES="" WEBROOT_CLEAN=() P="" VARIANT_SQL="" VARIANT=""
if [[ -n "$PLUGIN" ]]; then
    P="$PLUGIN/tests/integration"
    [[ -f "$P/test.conf" ]] || { echo "no $P/test.conf"; exit 2; }
    # shellcheck source=/dev/null
    source "$P/test.conf"
    FIX_CLEAN+=("$P/cleanup.sql") FIX_APPLY+=("$P/fixture.sql") EXP="$P/expected"
fi
VERSIONS="${VERSIONS:-5,6}"

site() {
    local v=$1 n=$(( $1 - 4 ))  # J4 = 4300x, J5 = 4301x, J6 = 4302x
    WEB="${TEST_WEB:-http://localhost:430${n}0}"
    DBHOST="${TEST_DBHOST:-127.0.0.1}"
    DBPORT="${TEST_DBPORT:-430${n}1}"
    DBUSER="${TEST_DBUSER:-jdev}"
    DBPASS="${TEST_DBPASS:-jdevpw}"
    DBNAME="${TEST_DBNAME:-jdevdb}"
    WEBROOT="${TEST_WEBROOT-$HOME/container/sitemap-dev/j$v/html}"
    NAME="j$v"
}

# webroot_files <copy|remove>: the plugin's tests/integration/webroot/ files (see "Files" above)
webroot_files() {
    local d
    [[ -n "$P" && ( -d "$P/webroot" || ${#WEBROOT_CLEAN[@]} -gt 0 ) ]] || return 0
    if [[ -z "$WEBROOT" || ! -w "$WEBROOT" ]]; then
        fail "web root not writable: '$WEBROOT' (TEST_WEBROOT)"; return 1
    fi
    for d in "${WEBROOT_CLEAN[@]}"; do
        [[ -n "$d" && "$d" != /* && "$d" != *..* ]] || { fail "WEBROOT_CLEAN: bad path '$d'"; return 1; }
        rm -rf "${WEBROOT:?}/$d"
    done
    if [[ $1 == copy && -d "$P/webroot" ]]; then cp -r "$P/webroot/." "$WEBROOT/"; fi
    return 0
}

db() { mariadb -h"$DBHOST" -P"$DBPORT" -u"$DBUSER" -p"$DBPASS" "$DBNAME" -N "$@"; }

# sql_file <file>...: run SQL files in one session, with #__, @@BASE@@ and @@ADMIN_HASH@@ replaced
sql_file() {
    cat "$@" | sed -e "s/#__/$PREFIX/g" -e "s#@@BASE@@#$WEB#g" -e "s#@@ADMIN_HASH@@#${ADMIN_HASH:-}#g" | db
}

phpmsgs() {
    grep -oE '<b>(Warning|Deprecated|Notice|Fatal error)</b>:[^<]*<b>[^<]*</b>( on line <b>[0-9]+</b>)?' \
        | sed 's/<[^>]*>//g' | sort -u | grep -vE "$KNOWN" || true
}

fail() { echo "  FAIL: $*"; status=1; }

# file_type <file name>: xml, _images.xml or _news.xml
file_type() {
    case "$1" in
        *_images.xml) echo _images.xml ;;
        *_news.xml)   echo _news.xml ;;
        *)            echo xml ;;
    esac
}

run_webcron() {
    local task resp msgs exitcode locked
    for task in "${TASKS[@]}"; do
        resp="$(curl -s -m 180 "$WEB/index.php?option=com_ajax&plugin=RunSchedulerWebcron&group=system&format=json&hash=$KEY&id=$task")"
        msgs="$(phpmsgs <<< "$resp")"
        [[ -n "$msgs" ]] && fail "PHP messages during task $task:" && echo "$msgs" | sed 's/^/    /'
        grep -q '"success":false' <<< "$resp" \
            && fail "webcron task $task: $(grep -o '{"success".*' <<< "$resp" | head -c 300)"
        read -r exitcode locked < <(db -e "SELECT IFNULL(last_exit_code, 'none'), IFNULL(locked, '-')
            FROM ${PREFIX}scheduler_tasks WHERE id = $task")
        [[ "$exitcode" == "0" ]] || fail "task $task exit code: $exitcode"
        [[ "$locked" == "-" ]] || fail "task $task is still locked (fatal error during the run?)"
    done
    return 0  # the last test above must not end the script (set -e)
}

run_backend() {
    local jar="$out/cookies" token page id f t msgs mod
    rm -f "$jar"
    token="$(curl -s -c "$jar" -b "$jar" "$WEB/administrator/index.php" \
        | grep -oE 'name="[a-f0-9]{32}" value="1"' | head -1 | cut -d'"' -f2)"
    [[ -n "$token" ]] || { fail "backend: no login form"; return; }
    curl -s -c "$jar" -b "$jar" -o /dev/null \
        --data-urlencode "username=$ADMIN_USER" --data-urlencode "passwd=$ADMIN_PASS" \
        -d "option=com_login&task=login&return=aW5kZXgucGhw&$token=1" "$WEB/administrator/index.php"
    page="$(curl -s -c "$jar" -b "$jar" "$WEB/administrator/index.php?option=com_schuweb_sitemap&view=sitemaps")"
    grep -q 'SW Test Sitemap' <<< "$page" || { fail "backend: login failed or sitemap list not shown"; return; }
    msgs="$(phpmsgs <<< "$page")"
    [[ -n "$msgs" ]] && fail "PHP messages in the backend sitemap list:" && echo "$msgs" | sed 's/^/    /'

    token="$(grep -oE 'name="[a-f0-9]{32}" value="1"' <<< "$page" | head -1 | cut -d'"' -f2)"
    [[ -n "$token" ]] || { fail "backend: no form token in the sitemap list"; return; }

    # edit form of a sitemap: shown without PHP messages, then closed again (check-in)
    page="$(curl -sL -c "$jar" -b "$jar" "$WEB/administrator/index.php?option=com_schuweb_sitemap&task=sitemap.edit&id=9000")"
    grep -q 'SW Test Sitemap' <<< "$page" || fail "backend: edit form of sitemap 9000 not shown"
    msgs="$(phpmsgs <<< "$page")"
    [[ -n "$msgs" ]] && fail "PHP messages in the backend edit form:" && echo "$msgs" | sed 's/^/    /'
    curl -sL -c "$jar" -b "$jar" -o /dev/null -d "task=sitemap.cancel&id=9000&$token=1" \
        "$WEB/administrator/index.php?option=com_schuweb_sitemap&view=sitemap&layout=edit&id=9000"

    # the toolbar tasks need the form token: a link without it must not write the file (CSRF)
    curl -sL -c "$jar" -b "$jar" -o /dev/null "$WEB/administrator/index.php?option=com_schuweb_sitemap&task=sitemaps.createxml&cid=9000"
    mod="$(curl -sI "$WEB/swtest.xml" | grep -i '^last-modified:' | cut -d' ' -f2- | tr -d '\r')"
    if [[ -n "$mod" && $(date -d "$mod" +%s) -ge $start ]]; then fail "backend: sitemaps.createxml without form token wrote the file"; fi

    for id in "${SITEMAPS[@]}"; do
        for f in ${SITEMAP_FILES[$id]}; do
            [[ "$f" =~ _[0-9]+\.xml$ ]] && continue  # part of a split sitemap, written with its index
            t="${TOOLBAR_TASK[$(file_type "$f")]}"
            page="$(curl -sL -c "$jar" -b "$jar" -d "task=sitemaps.$t&cid[]=$id&$token=1" \
                "$WEB/administrator/index.php?option=com_schuweb_sitemap&view=sitemaps")"
            msgs="$(phpmsgs <<< "$page")"
            [[ -n "$msgs" ]] && fail "PHP messages in backend task $t ($id):" && echo "$msgs" | sed 's/^/    /'
        done
    done
    return 0  # the last test above must not end the script (set -e)
}

# check_files <round>: download, check and normalise every XML file
check_files() {
    local round=$1 id f mod locs dups rel
    for id in "${SITEMAPS[@]}"; do
        for f in ${SITEMAP_FILES[$id]}; do
            if ! curl -sf -m 30 -o "$out/$f" "$WEB/$f"; then
                fail "$round: $f not found"; continue
            fi
            # the web server's Last-Modified header tells whether the file was really written now
            mod="$(curl -sI -m 10 "$WEB/$f" | sed -n 's/^[Ll]ast-[Mm]odified: //p' | tr -d '\r')"
            [[ -n "$mod" && "$(date -d "$mod" +%s)" -lt "$start" ]] && fail "$round: $f was not regenerated"
            if ! xmllint --noout "$out/$f" 2>"$out/$f.err"; then
                fail "$round: $f is not well-formed:"; sed 's/^/    /' "$out/$f.err" | head -5; continue
            fi
            locs="$(grep -oE '<loc>[^<]*' "$out/$f" | sed 's/<loc>//' || true)"  # an empty file must not end the script
            dups="$(echo "$locs" | grep . | sort | uniq -d || true)"
            rel="$(echo "$locs" | grep . | grep -vE '^https?://[^/]+' || true)"
            [[ -n "$dups" ]] && fail "$round: $f has duplicate URLs:" && echo "$dups" | sed 's/^/    /'
            [[ -n "$rel" ]] && fail "$round: $f has URLs that are not absolute:" && echo "$rel" | sed 's/^/    /'
            php "$T/normalize.php" xml "$out/$f" "$WEB" > "$out/$f.txt"
            echo "  $round: $f: $(grep -c . <<< "$locs" || true) URLs"
        done
    done
    return 0  # the last test above must not end the script (set -e)
}

# check_html [user]: read the HTML sitemaps as a guest, or as the logged-in test user (files *.user.html.txt)
check_html() {
    local who=${1:-guest} id html code msgs jar="$out/frontend-cookies" token suffix=""
    local curl_args=(-sL -m 60)
    if [[ "$who" == user ]]; then
        rm -f "$jar"
        token="$(curl -sL -c "$jar" -b "$jar" "$WEB/index.php?option=com_users&view=login" \
            | grep -oE 'name="[a-f0-9]{32}" value="1"' | head -1 | cut -d'"' -f2)"
        [[ -n "$token" ]] || { fail "frontend: no login form"; return 0; }
        curl -sL -c "$jar" -b "$jar" -o /dev/null \
            --data-urlencode "username=$ADMIN_USER" --data-urlencode "password=$ADMIN_PASS" \
            -d "option=com_users&task=user.login&return=&$token=1" "$WEB/index.php"
        curl_args+=(-c "$jar" -b "$jar")
        suffix=".user"
    fi
    for id in "${SITEMAPS[@]}"; do
        html="$out/sitemap-$id$suffix.html"
        code="$(curl "${curl_args[@]}" -o "$html" -w '%{http_code}' "$WEB/index.php?option=com_schuweb_sitemap&view=sitemap&id=$id")"
        [[ "$code" == "200" ]] || fail "HTML sitemap $id ($who): HTTP $code"
        msgs="$(phpmsgs < "$html")"
        [[ -n "$msgs" ]] && fail "PHP messages in HTML sitemap $id ($who):" && echo "$msgs" | sed 's/^/    /'
        php "$T/normalize.php" html "$html" "$WEB" > "$html.txt" || fail "HTML sitemap $id ($who) could not be read"
    done
    if [[ "$who" == user && -z "$PLUGIN" ]] && ! grep -q 'SW Registered Menu Item' "$out/sitemap-9000.user.html.txt"; then
        fail "frontend: login failed (registered menu item not shown)"
    fi
    return 0  # the last test above must not end the script (set -e)
}

# check_headings: page heading (h1) of the HTML sitemap 9000 with the Itemid of another page (fixture 9019,
# must show the sitemap title) and of sitemap 9001 with its own menu item (9020, its page heading)
check_headings() {
    local pair id itemid html
    for pair in 9000:9019 9001:9020; do
        id=${pair%:*} itemid=${pair#*:}
        html="$out/heading-$id.html"
        curl -sL -m 60 -o "$html" "$WEB/index.php?option=com_schuweb_sitemap&view=sitemap&id=$id&Itemid=$itemid"
        echo "sitemap $id, Itemid $itemid: $(php "$T/normalize.php" heading "$html" "$WEB" || echo '(not readable)')"
    done > "$out/headings.html.txt"
}

# compare <round>: compare the normalised output with the expected files (or write them with -a)
compare() {
    local round=$1 f b
    if [[ $ACCEPT -eq 1 && $round == webcron ]]; then
        local dest="$EXP"
        [[ -n "$VARIANT" && -d "$EXP-$VARIANT" ]] && dest="$EXP-$VARIANT"
        mkdir -p "$dest"
        cp "$out"/*.txt "$dest/"
        echo "  $round: expected files written to $dest - review them with git diff"
        return
    fi
    local e
    for f in "$out"/*.txt; do
        b="$(basename "$f")"
        # most specific wins: expected-j<N>/<round>/, expected-j<N>/, expected-<variant>/<round>/, expected-<variant>/,
        # expected/<round>/, expected/
        e="$EXP/$b"
        [[ -f "$EXP/$round/$b" ]] && e="$EXP/$round/$b"
        if [[ -n "$VARIANT" ]]; then
            [[ -f "$EXP-$VARIANT/$b" ]] && e="$EXP-$VARIANT/$b"
            [[ -f "$EXP-$VARIANT/$round/$b" ]] && e="$EXP-$VARIANT/$round/$b"
        fi
        [[ -f "$EXP-$NAME/$b" ]] && e="$EXP-$NAME/$b"
        [[ -f "$EXP-$NAME/$round/$b" ]] && e="$EXP-$NAME/$round/$b"
        if [[ ! -f "$e" ]]; then
            fail "$round: no expected file $b (run with -a once and review it)"
        elif ! diff -u --label "${e#"$(dirname "$EXP")"/}" --label "actual ($NAME, $round)" "$e" "$f" > "$out/diff"; then
            fail "$round: $b differs from the expected output:"; sed 's/^/    /' "$out/diff"
        fi
    done
    return 0  # the last test above must not end the script (set -e)
}

status=0
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

IFS=, read -ra VLIST <<< "$VERSIONS"
for v in "${VLIST[@]}"; do
    site "$v"
    echo "=== $NAME ($WEB)"
    if ! curl -s -o /dev/null -m 5 "$WEB/"; then
        echo "  not running, skipped"
        continue
    fi

    PREFIX="$(db -e "SELECT LEFT(TABLE_NAME, LENGTH(TABLE_NAME) - LENGTH('schuweb_sitemap'))
        FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME LIKE '%\_schuweb_sitemap'")"
    [[ -n "$PREFIX" ]] || { fail "no SchuWeb Sitemap tables in $DBNAME"; continue; }

    if [[ $CLEAN_ONLY -eq 1 ]]; then
        sql_file "${FIX_CLEAN[@]}"; webroot_files remove; echo "  test data removed"; continue
    fi

    KEY="$(db -e "SELECT JSON_VALUE(params, '$.webcron.key') FROM ${PREFIX}extensions
        WHERE type = 'component' AND element = 'com_scheduler' AND JSON_VALUE(params, '$.webcron.enabled') = '1'")"
    [[ -n "$KEY" ]] || { fail "webcron of the scheduler is not enabled"; continue; }

    # line count of each Joomla log before the run (a log created during the run is read from line 1)
    declare -A before=()
    logdir=""
    if [[ -n "$WEBROOT" && -d "$WEBROOT/administrator/logs" ]]; then
        logdir="$WEBROOT/administrator/logs"
        for f in "$logdir"/*.php; do
            if [[ -f "$f" ]]; then before[$f]=$(wc -l < "$f"); fi
        done
    fi

    # new random password for the temporary super user on every run
    ADMIN_PASS="$(head -c 18 /dev/urandom | base64 | tr -d '/+=')"
    ADMIN_HASH="$(php -r 'echo password_hash($argv[1], PASSWORD_BCRYPT);' "$ADMIN_PASS")"
    if [[ -n "$REQUIRES" && -z "$(db -e "SELECT 1 FROM ${PREFIX}extensions WHERE type = 'component' AND element = '$REQUIRES' AND enabled = 1")" ]]; then
        echo "  $REQUIRES not installed, skipped"; continue
    fi
    VARIANT=""
    if [[ -n "$VARIANT_SQL" ]]; then
        VARIANT="$(db -e "$(sed "s/#__/$PREFIX/g" <<< "$VARIANT_SQL")")"
        echo "  expected variant: ${VARIANT:-none}"
    fi
    webroot_files copy || continue
    sql_file "${FIX_CLEAN[@]}" "${FIX_APPLY[@]}"
    echo "  test data applied"

    out="$work/$NAME"
    mkdir -p "$out"

    # webcron round. 1 s margin: file mtimes have second resolution
    start=$(( $(date +%s) - 1 ))
    run_webcron
    check_files webcron
    check_html
    check_html user
    [[ -n "$PLUGIN" ]] || check_headings
    compare webcron

    # backend round: same expectation (the HTML sitemap is checked again as a guest)
    sleep 1
    start=$(date +%s)
    rm -f "$out"/*.txt
    run_backend
    check_files backend
    check_html
    check_html user
    [[ -n "$PLUGIN" ]] || check_headings
    compare backend  # also with -a: a difference to the webcron round needs a round override

    for f in ${logdir:+"$logdir"/*.php}; do
        if [[ ! -f "$f" ]]; then continue; fi
        new="$(tail -n +"$(( ${before[$f]:-0} + 1 ))" "$f" | grep -E 'WARNING|ERROR|CRITICAL|EMERGENCY' | grep -vE "$KNOWN" || true)"
        [[ -n "$new" ]] && fail "new entries in $(basename "$f"):" && echo "$new" | sed 's/^/    /'
    done
    unset before

    if [[ $KEEP -eq 1 ]]; then
        echo "  test data kept: $WEB/index.php?option=com_schuweb_sitemap&view=sitemap&id=9000 (and id=9001)"
        echo "  backend login: $ADMIN_USER / $ADMIN_PASS (removed with dev/test.sh -c)"
    else
        sql_file "${FIX_CLEAN[@]}"
        webroot_files remove
    fi
done

[[ $status -eq 0 ]] && echo "OK" || echo "FAILED"
exit $status
