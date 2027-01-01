#!/usr/bin/env bash
# Install and update test of a built package in ~/container/sitemap-install-test (see CLAUDE.md).
#
# Usage (from the repo root, with the install-test stack running):
#   dev/install-test.sh <new zip> [<old zip>]
#   dev/install-test.sh -v 6 -b <core zip> <new plugin zip> <old plugin zip>   # plugin repo
#
#   <new zip>   the package to test
#   <old zip>   the previous release (default for the core: pkg_schuweb_sitemap_<last tag>_*.zip
#               from ~/Dokumente/SchuWebExt/releases or ~/Git/packages/SchuWeb_Sitemap)
#   -b <zip>    installed before the old / new zip in both rounds (e.g. the core package for a plugin test),
#               can be given more than once
#   -v 4,5,6    Joomla versions (default: 4,5,6 for the core, where J4 only checks that the install is refused;
#               5,6 for a plugin test and -i)
#   -k          keep the work folder with the saved pages and dev/test.sh output
#   -i          only install the given zips (e.g. third party components for plugin tests), no test:
#               dev/install-test.sh -i -v 6 pkg_kunena_v7.1.1.zip ...  They stay installed.
#
# What it does per site (the site is changed; it is a test site):
#   0. checks that the DB belongs to the install-test web root (the dev stack uses the same ports),
#      adds a temporary super user with a random password and enables the scheduler webcron
#   1. fresh install: removes SchuWeb Sitemap (package + all plugins of the group schuweb_sitemap),
#      installs base + new zip, checks messages and versions, checks that the package enabled the sitemap
#      plugins of installed components (core test only), enables the others, runs dev/test.sh
#   2. update: removes everything again, installs base + old zip, creates a sitemap through the edit form
#      (main menu, priority 0.8, daily, default sitemap), writes its XML and loads the dev/test.sh data,
#      installs the new zip over it and checks:
#        versions, sitemap rows and plugin params unchanged, the edit form shows and saves the old values,
#        sitemap list and HTML sitemap without PHP messages, XML files written, well-formed, with 0.8 / daily,
#        dev/test.sh on the updated site
#   3. no new WARNING / ERROR lines in the Joomla logs, removes the temporary super user
#
# Joomla 4 (core test): SchuWeb Sitemap 6 needs Joomla 5, so the new zip must be refused, with and without
# the old version installed, and the old version must stay as it is.
set -euo pipefail

# the core repo (this script also runs from a plugin repo: ../SchuWeb-Sitemap/dev/install-test.sh)
REPO="$(cd "$(dirname "$0")/.." && pwd)"
STACK="${STACK:-$HOME/container/sitemap-install-test}"  # STACK=~/container/sitemap-dev with -i installs into the dev sites
FORM="$REPO/dev/lib/form-body.php"
VERSIONS="" KEEP=0
BASE=()
ADMIN_ID=9900 ADMIN_USER=swit-admin

INSTALL_ONLY=0
while getopts "v:b:ki" o; do
    case $o in
        v) VERSIONS=$OPTARG ;;
        b) BASE+=("$(realpath "$OPTARG")") ;;
        k) KEEP=1 ;;
        i) INSTALL_ONLY=1 ;;
        *) sed -n '2,33p' "$0"; exit 2 ;;
    esac
done
shift $((OPTIND - 1))
[[ $# -ge 1 ]] || { sed -n '2,33p' "$0"; exit 2; }

if [[ $INSTALL_ONLY -eq 1 ]]; then
    ZIPS=()
    for z in "$@"; do [[ -f "$z" ]] || { echo "not found: $z"; exit 2; }; ZIPS+=("$(realpath "$z")"); done
    NEW="" OLD=""
else
NEW="$(realpath "$1")"
if [[ $# -ge 2 ]]; then
    OLD="$(realpath "$2")"
else
    tag="$(git describe --tags --abbrev=0)"
    OLD="$(find "$HOME/Dokumente/SchuWebExt/releases" "$HOME/Git/packages/SchuWeb_Sitemap" -maxdepth 3 \
        -name "pkg_schuweb_sitemap_${tag}_*.zip" 2>/dev/null | sed -n 1p || true)"
    [[ -n "$OLD" ]] || { echo "no zip of the last release $tag found, give <old zip>"; exit 2; }
fi
for z in "$NEW" "$OLD" "${BASE[@]}"; do [[ -f "$z" ]] || { echo "not found: $z"; exit 2; }; done
echo "new: $(basename "$NEW")"
echo "old: $(basename "$OLD")"
for z in "${BASE[@]}"; do echo "base: $(basename "$z")"; done
# Joomla refuses a downgrade, so the update round needs a higher version (e.g. X.Y.Z-test1, not 0.0.0)
zipver() { unzip -p "$1" '*.xml' 2>/dev/null | grep -oE '<version>[^<]+' | sed -n 1p | cut -d'>' -f2; }
if ! php -r 'exit(version_compare($argv[1], $argv[2], ">") ? 0 : 1);' "$(zipver "$NEW")" "$(zipver "$OLD")"; then
    echo "new version $(zipver "$NEW") is not higher than old version $(zipver "$OLD"): Joomla refuses the update"
    echo "build the test package with a higher version, e.g. dev/build.sh X.Y.Z-test1"
    exit 2
fi
fi

if [[ -z "$VERSIONS" ]]; then
    VERSIONS="5,6"
    [[ $INSTALL_ONLY -eq 1 || ${#BASE[@]} -gt 0 ]] || VERSIONS="4,5,6"
fi

work="$(mktemp -d)"
if [[ $KEEP -eq 1 ]]; then echo "work folder: $work"; else trap 'rm -rf "$work"' EXIT; fi
status=0

fail() { echo "  FAIL: $*"; status=1; }
ok() { echo "  ok: $*"; }

site() {
    local n=$(( $1 - 4 ))  # J4 = 4300x, J5 = 4301x, J6 = 4302x
    J=$1 WEB="http://localhost:430${n}0" PORT="430${n}1" ROOT="$STACK/j$1/html"
    JAR="$work/j$1.cookies"
}
db() { mariadb -h127.0.0.1 -P"$PORT" -ujdev -pjdevpw jdevdb -N "$@"; }
http() { curl -s -L -m 180 -c "$JAR" -b "$JAR" "$@"; }
# (grep and sed read all input: an early exit like head / grep -q makes curl fail with SIGPIPE under pipefail)
token() { grep -oE 'name="[a-f0-9]{32}" value="1"' | sed -n 1p | cut -d'"' -f2; }
phpmsgs() {
    grep -oE '<b>(Warning|Deprecated|Notice|Fatal error|Parse error)</b>:[^<]*<b>[^<]*</b>( on line <b>[0-9]+</b>)?' \
        | sed 's/<[^>]*>//g' | sort -u || true
}
# Joomla messages of the "error" / "danger" type of a page
errmsgs() { grep -oE '"(error|danger)":\[[^]]*\]' || true; }
check_page() {  # check_page <file> <what>
    local m
    m="$(phpmsgs < "$1")"; [[ -z "$m" ]] || { fail "PHP messages in $2:"; echo "$m" | sed 's/^/    /'; }
    m="$(errmsgs < "$1")"; [[ -z "$m" ]] || { fail "error messages in $2:"; echo "$m" | sed 's/^/    /'; }
}

login() {
    local t
    rm -f "$JAR"
    t="$(http "$WEB/administrator/index.php" | token)"
    [[ -n "$t" ]] || { fail "no backend login form"; return 1; }
    http -o "$work/login.html" --data-urlencode "username=$ADMIN_USER" --data-urlencode "passwd=$ADMIN_PASS" \
        -d "option=com_login&task=login&return=aW5kZXgucGhw&$t=1" "$WEB/administrator/index.php"
    http -o "$work/manage.html" "$WEB/administrator/index.php?option=com_installer&view=manage"
    grep -q 'com_installer' "$work/manage.html" || { fail "backend login failed"; return 1; }
}

versions() {
    db -e "SELECT CONCAT(IF(folder = '', '', CONCAT(folder, '/')), element), JSON_VALUE(manifest_cache, '$.version')
        FROM ${PRE}extensions WHERE element LIKE '%schuweb_sitemap%' OR folder = 'schuweb_sitemap'
        OR (folder = 'task' AND element = 'schuwebsitemap') ORDER BY 1"
}

install() {  # install <zip>
    local t f="$work/j$J.install.html"
    t="$(http "$WEB/administrator/index.php?option=com_installer&view=install" | token)"
    http -o "$f" -F "install_package=@$1" -F installtype=upload -F task=install.install -F "$t=1" \
        "$WEB/administrator/index.php?option=com_installer&view=install"
    check_page "$f" "install of $(basename "$1")"
    # with opcache.revalidate_freq=2 the old code can run up to 2 s longer
    sleep 3
}

# uninstall_all: the package first, then whatever is left in the plugin group schuweb_sitemap
uninstall_all() {
    local ids t args
    for q in "element = 'pkg_schuweb_sitemap'" \
             "(type = 'plugin' AND folder = 'schuweb_sitemap') OR element IN ('com_schuweb_sitemap', 'schuweb_sitemap')"; do
        ids="$(db -e "SELECT extension_id FROM ${PRE}extensions WHERE $q")"
        [[ -n "$ids" ]] || continue
        t="$(http "$WEB/administrator/index.php?option=com_installer&view=manage" | token)"
        args=(-d "task=manage.remove" -d "boxchecked=1" -d "$t=1")
        for id in $ids; do args+=(-d "cid[]=$id"); done
        http -o "$work/j$J.uninstall.html" "${args[@]}" "$WEB/administrator/index.php?option=com_installer&view=manage"
        check_page "$work/j$J.uninstall.html" "uninstall"
    done
    [[ -z "$(versions)" ]] || fail "not everything was uninstalled: $(versions | tr '\n' ' ')"
}

expect_version() {  # expect_version <zip>: the parts of the zip have its version
    local v name wrong
    v="$(unzip -p "$1" '*.xml' 2>/dev/null | grep -oE '<version>[^<]+' | sed -n 1p | cut -d'>' -f2)"
    if [[ ${#BASE[@]} -eq 0 ]]; then
        wrong="$(versions | awk -v v="$v" '$2 != v')"
    else
        # plugin test: only the plugin of the zip (manifest <element>.xml), the base zips have their own version
        name="$(unzip -l "$1" | grep -oE '[a-z0-9_]+\.xml$' | sed -n 1p | sed 's/\.xml$//')"
        wrong="$(versions | awk -v v="$v" -v n="schuweb_sitemap/$name" '$1 == n && $2 != v')"
        [[ -n "$(versions | grep "^schuweb_sitemap/$name	")" ]] || wrong="plugin $name not installed"
    fi
    if [[ -n "$v" && -z "$wrong" ]]; then ok "installed version $v"; else fail "expected version $v, got:"; versions | sed 's/^/    /'; fi
}

enable_plugins() {  # enable_plugins [-c]: -c = the package install must have enabled the plugins of enabled components
    local off must
    off="$(db -e "SELECT element FROM ${PRE}extensions WHERE type = 'plugin' AND folder = 'schuweb_sitemap' AND enabled = 0" | tr '\n' ' ')"
    if [[ "${1:-}" == "-c" && ${#BASE[@]} -eq 0 ]]; then
        must="$(db -e "SELECT p.element FROM ${PRE}extensions p JOIN ${PRE}extensions c
            ON c.type = 'component' AND c.element = CONCAT('com_', p.element) AND c.enabled = 1
            WHERE p.type = 'plugin' AND p.folder = 'schuweb_sitemap' AND p.enabled = 0" | tr '\n' ' ')"
        if [[ -n "$must" ]]; then fail "sitemap plugins of installed components disabled after install: $must"; else ok "sitemap plugins enabled by the install"; fi
    fi
    [[ -z "$off" ]] || echo "  note: sitemap plugins disabled after install: $off(enabled for the test)"
    db -e "UPDATE ${PRE}extensions SET enabled = 1 WHERE type = 'plugin' AND folder = 'schuweb_sitemap'"
}

# check_refused <zip>: the zip must not install here and must not change what is installed
check_refused() {
    local f="$work/j$J.refused.html" t was
    was="$(versions)"
    t="$(http "$WEB/administrator/index.php?option=com_installer&view=install" | token)"
    http -o "$f" -F "install_package=@$1" -F installtype=upload -F task=install.install -F "$t=1" \
        "$WEB/administrator/index.php?option=com_installer&view=install"
    [[ "$(versions)" == "$was" ]] && ok "refused, installed: ${was:-nothing}" || { fail "installed on Joomla $J:"; versions | sed 's/^/    /'; }
    grep -qE 'Joomla!? (version )?5\.0|5\.0' <(grep -oE '"(warning|error|danger)":\[[^]]*\]' "$f") || fail "no message about the minimum Joomla version"
}

# The package has the update site of version 4 as well, like sites that came from there on Joomla 4 (#172)
OLD_FEED=https://raw.githubusercontent.com/svanschu/SchuWeb-Sitemap/master/update/schuweb_sitemap.xml
add_old_update_site() {
    db -e "INSERT INTO ${PRE}update_sites (name, type, location, enabled, last_check_timestamp, extra_query)
            VALUES ('SchuWeb Sitemap Update Site', 'extension', '$OLD_FEED', 1, 0, '');
        INSERT INTO ${PRE}update_sites_extensions (update_site_id, extension_id)
            SELECT LAST_INSERT_ID(), extension_id FROM ${PRE}extensions WHERE element = 'pkg_schuweb_sitemap'"
}
check_update_sites() {  # only the current update site is left
    local sites
    sites="$(db -e "SELECT TRIM(s.location) FROM ${PRE}update_sites s JOIN ${PRE}update_sites_extensions x USING (update_site_id)
        JOIN ${PRE}extensions e USING (extension_id) WHERE e.element = 'pkg_schuweb_sitemap'")"
    if [[ "$sites" == */SchuWeb-Sitemap/main/update.xml && $(wc -l <<< "$sites") -eq 1 ]]; then ok "only the current update site"
    else fail "update sites of the package:"; echo "$sites" | sed 's/^/    /'; fi
}

# run_test [-k]: dev/test.sh on this site
run_test() {
    local out="$work/j$J.test.txt"
    TEST_WEBROOT="$ROOT" "$REPO/dev/test.sh" -v "$J" "$@" > "$out" 2>&1 || true
    if grep -q '^OK' "$out"; then ok "dev/test.sh"; return; fi
    fail "dev/test.sh:"; grep -vE 'URLs$|^===' "$out" | sed 's/^/  /'
}

edit_form() {  # edit_form <id>: saves the edit page to $work/j$J.edit.html
    http -o "$work/j$J.edit.html" "$WEB/administrator/index.php?option=com_schuweb_sitemap&task=sitemap.edit&id=$1"
    check_page "$work/j$J.edit.html" "sitemap edit form"
}

save_form() {  # save_form <id> [name=value ...]: posts the saved edit page with task=sitemap.save
    local id=$1 body; shift
    body="$(php "$FORM" "$work/j$J.edit.html" sitemap-form task=sitemap.save "$@")"
    http -o "$work/j$J.save.html" --data "$body" \
        "$WEB/administrator/index.php?option=com_schuweb_sitemap&view=sitemap&layout=edit&id=$id"
    check_page "$work/j$J.save.html" "sitemap save"
}

write_xml() {  # write_xml <id>: the three toolbar tasks, posted with the form token of the list like the toolbar
    local t tok
    tok="$(http "$WEB/administrator/index.php?option=com_schuweb_sitemap&view=sitemaps" | token)"
    [[ -n "$tok" ]] || { fail "no form token in the sitemap list"; return 0; }
    for t in createxml createxmlnews createxmlimages; do
        http -o "$work/j$J.task.html" -d "task=sitemaps.$t&cid[]=$1&$tok=1" \
            "$WEB/administrator/index.php?option=com_schuweb_sitemap&view=sitemaps"
        check_page "$work/j$J.task.html" "toolbar task $t"
    done
}

sitemap_row() { db -e "SELECT id, title, alias, state, is_default, access, selections, attribs, excluded_items
    FROM ${PRE}schuweb_sitemap WHERE id = $1"; }

IFS=, read -ra VLIST <<< "$VERSIONS"
for v in "${VLIST[@]}"; do
    site "$v"
    echo "=== j$J ($WEB)"
    if ! curl -s -o /dev/null -m 5 "$WEB/"; then fail "not running"; continue; fi

    # the dev stack uses the same ports: only go on if the DB belongs to the install-test web root
    PRE="$(grep -oE "dbprefix = '[^']*'" "$ROOT/configuration.php" | cut -d"'" -f2)"
    if [[ -z "$PRE" || -z "$(db -e "SHOW TABLES LIKE '${PRE//_/\\_}extensions'")" ]]; then
        fail "the DB on port $PORT doesn't belong to $ROOT (dev stack running?)"; continue
    fi

    declare -A before=()
    for f in "$ROOT"/administrator/logs/*.php; do
        if [[ -f "$f" ]]; then before[$f]=$(wc -l < "$f"); fi
    done

    ADMIN_PASS="$(head -c 18 /dev/urandom | base64 | tr -d '/+=')"
    hash="$(php -r 'echo password_hash($argv[1], PASSWORD_BCRYPT);' "$ADMIN_PASS")"
    db -e "DELETE FROM ${PRE}user_usergroup_map WHERE user_id = $ADMIN_ID; DELETE FROM ${PRE}users WHERE id = $ADMIN_ID;
        INSERT INTO ${PRE}users (id, name, username, email, password, block, sendEmail, registerDate, params, activation, requireReset)
        VALUES ($ADMIN_ID, 'SW Install Test', '$ADMIN_USER', '$ADMIN_USER@example.invalid', '$hash', 0, 0, UTC_TIMESTAMP(), '{}', '', 0);
        INSERT INTO ${PRE}user_usergroup_map (user_id, group_id) VALUES ($ADMIN_ID, 8);"
    # dev/test.sh runs the scheduler tasks via webcron
    db -e "UPDATE ${PRE}extensions SET params = JSON_SET(IF(JSON_VALID(params), params, '{}'),
            '$.webcron', JSON_OBJECT('enabled', '1', 'key', IFNULL(JSON_VALUE(params, '$.webcron.key'), '$(head -c 12 /dev/urandom | xxd -p)')))
        WHERE type = 'component' AND element = 'com_scheduler'"

    if [[ $INSTALL_ONLY -eq 1 ]]; then
        if login; then
            for z in "${ZIPS[@]}"; do s0=$status; install "$z"; [[ $status -ne $s0 ]] || ok "installed $(basename "$z")"; done
        fi
    elif [[ $J -eq 4 && ${#BASE[@]} -eq 0 ]]; then
        if login; then
            echo "--- must be refused on Joomla 4"
            uninstall_all
            check_refused "$NEW"
            install "$OLD"
            expect_version "$OLD"
            check_refused "$NEW"
        fi
    elif login; then
        echo "--- fresh install"
        uninstall_all
        for z in "${BASE[@]}" "$NEW"; do install "$z"; done
        expect_version "$NEW"
        enable_plugins -c
        run_test

        echo "--- update from $(basename "$OLD")"
        uninstall_all
        for z in "${BASE[@]}" "$OLD"; do install "$z"; done
        expect_version "$OLD"
        enable_plugins
        # the sitemap is created before the dev/test.sh data: its ids 9000-9099 are removed by dev/test.sh
        http -o "$work/j$J.edit.html" "$WEB/administrator/index.php?option=com_schuweb_sitemap&task=sitemap.add"
        save_form 0 'jform[title]=Install Test' 'jform[alias]=install-test' 'jform[state]=1' 'jform[is_default]=1' \
            'jform[selections][mainmenu][enabled]=1' 'jform[selections][mainmenu][priority]=0.8' \
            'jform[selections][mainmenu][changefreq]=daily' 'jform[attribs][compress_xml]=0'
        id="$(db -e "SELECT id FROM ${PRE}schuweb_sitemap WHERE alias = 'install-test'")"
        if [[ -n "$id" && $id -ge 9000 && $id -le 9099 ]]; then fail "sitemap id $id is in the range of dev/test.sh"; id=""; fi
        # test data for the update: the old version may not pass dev/test.sh, so its result is not checked
        TEST_WEBROOT= "$REPO/dev/test.sh" -v "$J" -k > /dev/null 2>&1 || true
        [[ -n "$(db -e "SELECT id FROM ${PRE}schuweb_sitemap WHERE id = 9000")" ]] && ok "dev/test.sh data loaded" \
            || fail "dev/test.sh data not loaded"
        if [[ -z "$id" ]]; then
            fail "old version: sitemap not saved through the edit form (or id in the dev/test.sh range)"
        else
            write_xml "$id"
            sitemap_row "$id" > "$work/row.before"
            db -e "SELECT element, enabled, params FROM ${PRE}extensions WHERE folder = 'schuweb_sitemap'" > "$work/plg.before"
            db -e "SELECT COUNT(*) FROM ${PRE}schuweb_sitemap" > "$work/count.before"
            [[ ${#BASE[@]} -gt 0 ]] || add_old_update_site
            start=$(date +%s); sleep 1

            install "$NEW"
            expect_version "$NEW"
            [[ ${#BASE[@]} -gt 0 ]] || check_update_sites
            sitemap_row "$id" | diff "$work/row.before" - > /dev/null && ok "sitemap row unchanged" || fail "sitemap row changed by the update"
            db -e "SELECT element, enabled, params FROM ${PRE}extensions WHERE folder = 'schuweb_sitemap'" \
                | diff "$work/plg.before" - > /dev/null && ok "plugin state and params unchanged" || fail "plugin state or params changed by the update"
            db -e "SELECT COUNT(*) FROM ${PRE}schuweb_sitemap" | diff -q "$work/count.before" - > /dev/null || fail "number of sitemaps changed"

            edit_form "$id"
            shown="$(php "$FORM" "$work/j$J.edit.html" sitemap-form | tr '&' '\n' | php -r 'while ($l = fgets(STDIN)) echo urldecode($l);')"
            for want in 'jform[selections][mainmenu][enabled]=1' 'jform[selections][mainmenu][priority]=0.8' \
                        'jform[selections][mainmenu][changefreq]=daily' 'jform[is_default]=1'; do
                grep -qxF "$want" <<< "$shown" || fail "edit form doesn't show $want"
            done
            save_form "$id"
            # the form also lists menus without selection; only the main menu entry must stay the same
            php -r '$a = json_decode($argv[1], true)["mainmenu"] ?? []; $b = json_decode($argv[2], true)["mainmenu"] ?? [];
                ksort($a); ksort($b); exit($a == $b ? 0 : 1);' \
                "$(cut -f7 "$work/row.before")" "$(sitemap_row "$id" | cut -f7)" \
                && ok "edit form shows and saves the old values" || fail "main menu selection changed by saving the form"

            http -o "$work/j$J.list.html" "$WEB/administrator/index.php?option=com_schuweb_sitemap&view=sitemaps"
            check_page "$work/j$J.list.html" "sitemap list"
            grep -q 'Install Test' "$work/j$J.list.html" || fail "sitemap list doesn't show the sitemap"
            code="$(curl -sL -m 60 -o "$work/j$J.front.html" -w '%{http_code}' "$WEB/index.php?option=com_schuweb_sitemap&view=sitemap&id=$id")"
            [[ "$code" == 200 ]] || fail "HTML sitemap: HTTP $code"
            check_page "$work/j$J.front.html" "HTML sitemap (guest)"
            grep -q '<title>Install Test' "$work/j$J.front.html" || fail "HTML sitemap: page title is not the sitemap title"

            # files written before (e.g. by saving the form) are older than $start: this checks the toolbar
            sleep 1; start=$(date +%s)
            write_xml "$id"
            for f in sitemap.xml sitemap_news.xml sitemap_images.xml; do
                if [[ ! -f "$ROOT/$f" || $(stat -c %Y "$ROOT/$f") -lt $start ]]; then fail "$f not written"; continue; fi
                curl -s -m 30 -o "$work/$f" "$WEB/$f"
                xmllint --noout "$work/$f" 2>/dev/null || fail "$f is not well-formed"
            done
            grep -q '<priority>0.8</priority>' "$work/sitemap.xml" && grep -q '<changefreq>daily</changefreq>' "$work/sitemap.xml" \
                && ok "XML files written, main menu with 0.8 / daily" || fail "sitemap.xml without the priority / changefreq of the sitemap"
        fi
        run_test
    fi

    for f in "$ROOT"/administrator/logs/*.php; do
        if [[ ! -f "$f" ]]; then continue; fi
        new="$(tail -n +"$(( ${before[$f]:-0} + 1 ))" "$f" | grep -E 'WARNING|ERROR|CRITICAL|EMERGENCY' || true)"
        if [[ -n "$new" ]]; then fail "new entries in $(basename "$f"):"; echo "$new" | sed 's/^/    /'; fi
    done
    unset before

    db -e "DELETE FROM ${PRE}user_usergroup_map WHERE user_id = $ADMIN_ID; DELETE FROM ${PRE}users WHERE id = $ADMIN_ID;
        DELETE FROM ${PRE}session WHERE userid = $ADMIN_ID"
done

echo
[[ $status -eq 0 ]] && echo "OK" || echo "FAILED"
exit $status
