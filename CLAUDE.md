# SchuWeb Sitemap

Sitemap generator for Joomla (HTML sitemap view + static XML / news / image sitemaps).
Released as one package (`pkg_schuweb_sitemap`) that must run on **Joomla 5 and 6** at the same time.
5.3.4 is the last release for Joomla 4 (its `update.xml` block stays at 5.3.4).

## Repository layout

```
src/
  pkg_schuweb_sitemap.xml, install.script.php   package manifest + package install script
  extension.script.php                          component install script
  administrator/components/com_schuweb_sitemap  backend (manifest schuweb_sitemap.xml, sql/, forms/, src/, tmpl/)
  components/com_schuweb_sitemap                frontend (src/Model, src/Event, src/View, tmpl/)
  libraries/schuweb_sitemap                     small library (Button/DefaultButton)
  media/com_schuweb_sitemap                     css/js/images
  plugins/schuweb_sitemap/{content,newsfeeds}   bundled sitemap plugins
  plugins/task/schuwebsitemap                   scheduler task: regenerates the XML files
builder.xml      Phing build (creates package zip)
update.xml       Joomla update server feed (one <update> per Joomla major: 6, 5; the last one for 4 is 5.3.4)
changelog.xml    Joomla changelog feed (<fix>/<addition>/<change>/<remove>/<note>)
dev/             container dev setup script, build.sh, qa.sh (static checks), test.sh (integration test),
                 install-test.sh (install + update test of a built zip), release-check.sh (all of them in one run)
tests/integration/   fixture.sql, cleanup.sql, normalize.php, expected/ (integration test data)
.github/workflows/qa.yml   GitHub Actions: runs dev/qa.sh on push/PR
.github/workflows/deps-watch.yml   weekly check for new releases of Joomla and the integrated components
```

Namespaces: component `SchuWeb\Component\Sitemap\{Site,Administrator}`, plugins `SchuWeb\Plugin\SchuWeb_Sitemap\<Name>`.

### Separate plugin repositories (siblings in `~/Git`, same layout: `src/<element>/`, `builder.xml`, `update.xml`, `changelog.xml`, `dev/`)

| Repo | Plugin element | Status |
|------|----------------|--------|
| SchuWeb-Sitemap-DPCalendar | dpcalendar | active |
| SchuWeb-Sitemap-Kunena | kunena | active |
| SchuWeb-Sitemap-Weblinks | weblinks | active |
| SchuWeb-Sitemap-Zoo | zoo | active |
| SchuWeb-Sitemap-Ignite-Gallery | ignitegallery | active |
| SchuWeb-Sitemap-Virtuemart | – | on hold, not adapted to the event API; do not touch unless asked |
| SchuWeb-Sitemap-SobiPro | – | retired (SobiPro discontinued end of 2026) |

## Architecture

- Frontend `Site\Model\SitemapModel` loads the menus of a sitemap and builds a node tree
  (`getNodes()` → `getMenus()` → `getSubNodes()`).
- Extensions add content via plugins in group **`schuweb_sitemap`** (`CMSPlugin` + `SubscriberInterface`).
  Two events are dispatched on the model's dispatcher:
  - `onGetMenus` → `Site\Event\MenuItemPrepareEvent` (`getMenuItem()`): adjust a menu item before it is used.
  - `onGetTree` → `Site\Event\TreePrepareEvent` (`getSitemap()`, `getNode()`): append child nodes for a menu item.
  - `onGetImages` → `Site\Event\ImagesPrepareEvent` (`getText()`, result-aware, array results). This one is dispatched
    by the **content plugin** (not the model), for each article's text in image sitemap mode. Gallery plugins
    (e.g. Ignite Gallery) answer it with the images they find embedded in the article.
- Plugins add children by building `\stdClass` nodes (`id`, `uid`, `name`, `link`, `priority`, `changefreq`,
  `modified`, `expandible`, `browserNav`, optional `images`/`newsItem`) and attaching them as
  `$parent->subnodes->$uid = $node`. `uid` = parent uid + type letter + id (e.g. `c12`, `i34`).
- Plugins must check the output mode on the sitemap model: `isXmlsitemap()`, `isNewssitemap()`, `isImagesitemap()`.
  They must only add items that are public and published in XML mode (access level / publish dates / language).
- `Site\Model\SitemapXmlModel` renders the tree with `XMLWriter` and writes static files to `JPATH_SITE`:
  `sitemap.xml` (default sitemap) or `<name>.xml`, plus the `_news` / `_images` suffixes.
  More than 50,000 URLs (news: 1,000) or 45 MB are split into `<file>_1.xml`, `<file>_2.xml`, … and the file with the
  known name becomes the `<sitemapindex>`; parts that are no longer needed are deleted. It is triggered from the backend
  toolbar (`sitemaps.createxml*`) and from the task plugin.
- The static plugin interface (`SchuWeb_Sitemap_<element>::getTree()` / `prepareMenuItem()`) was removed in 6.0.0;
  SchuWeb plugins before 5.2.0 still used it, the package installer names them.
- Site URLs are built with `Site\Helper\RouteHelper::link()`, never `Route::link('site', …)`: component routers read
  the menu from `Factory::getApplication()`, which gives other URLs in the backend.

## Compatibility rules (J5 + J6, PHP 8.1 – 8.5)

- Only use APIs that exist in **both** Joomla versions without the backward-compat plugins:
  - no `Factory::getDbo()` (use `Factory::getContainer()->get(DatabaseInterface::class)` or `DatabaseAwareTrait`)
  - no `CMSObject`, no `J*` legacy class aliases
  - prefer `$app->getInput()` / `$app->getIdentity()` over deprecated `$app->input` / `Factory::getUser()`
  - when unsure, check the deprecation notes in the J6 core source (see below)
- Make nullable parameters explicit (`?Type $x = null`); implicit nullable is deprecated since PHP 8.4.
- Avoid dynamic properties on classes (deprecated in 8.2) – `\stdClass` nodes are fine.
- Installed sites get every release as an update. If a change touches stored data (DB schema, params/`selections`
  JSON formats, option names, file names/locations), the migration goes into the same commit:
  `sql/updates/mysql/X.Y.Z.sql`, conversion in the install script, removal of obsolete files, or code that still
  reads the old format.
- Joomla core source for checking what an API looks like in each version:
  `~/container/sitemap-dev/{j4,j5,j6}/html/libraries/src/`.
- Code style: PSR-12, 4 spaces. Every PHP file starts with the docblock header
  (`@version sw.build.version`, copyright, GPL-3.0-or-later, author) and `\defined('_JEXEC') or die;`.

## Build placeholders

`sw.build.version`, `sw.build.date`, `sw.build.dstamp` are replaced by Phing at build time.
**Never replace them with real values in the source**: manifests, docblocks and the package file list depend on them.

`__BUMP_VERSION__` is different: use it in `@since` tags of **new** classes and methods while developing.
It is not touched by the build. Replace it in the code with the exact release version just before a release.

## Language files

INI files exist in en-GB (source of truth) plus cs-CZ, es-ES, fa-IR, fr-FR, nl-NL, ru-RU.
When adding a string, add it to en-GB; also register new language files in the matching manifest `<languages>` block.

## Dev environment (podman)

`~/container/sitemap-dev/podman-compose.yml`. The containers are **not** always running; ask before starting them.
The stack runs **rootless**, no sudo: `podman-compose up -d db-j5 php-j5` (Claude can start/stop it after asking).
`userns_mode: keep-id` maps www-data (33) and mysql (999) in the containers to the host user, so web roots and DB
dirs belong to the host user (editable without sudo). Requires the host AppArmor override
`/etc/apparmor.d/local/usr.sbin.apache2` with `signal (receive) peer=crun,`: without it the host's apache2 profile
attaches to the containerised Apache and the containers can't be stopped. Same setup in `sitemap-install-test` and
`~/container/jed-checker`. Query the DB from the host: `mariadb -h127.0.0.1 -P43011 -ujdev -pjdevpw jdevdb`.

| Joomla | Web | MariaDB (host) | Xdebug port | Web root on host |
|--------|-----|----------------|-------------|------------------|
| J4 | http://localhost:43000 | 43001 | 9003 | `~/container/sitemap-dev/j4/html` |
| J5 | http://localhost:43010 | 43011 | 9004 | `~/container/sitemap-dev/j5/html` |
| J6 | http://localhost:43020 | 43021 | 9005 | `~/container/sitemap-dev/j6/html` |

- DB: `jdevdb`, user `jdev` / `jdevpw` (dev only). DB host inside the network: `db-j4|db-j5|db-j6`.
- Every repo is mounted into the PHP containers at `/<RepoName>` (e.g. `/SchuWeb-Sitemap`); the Joomla trees contain
  symlinks to those paths, so source edits are live. `dev/setup-dev-container.sh` creates **all** links, including the
  sibling plugin repos. Run it inside the container (no argument) or on the host as `dev/setup-dev-container.sh <webroot>`.
  It is safe to run again. The links point at container paths and therefore dangle on the host.
  `plugins/schuweb_sitemap` must be a real directory with one link per plugin. A link to the whole folder makes other
  scripts write into the git tree.
- Container service names: `php-j4|php-j5|php-j6`, e.g. `podman-compose exec php-j6 bash` from `~/container/sitemap-dev`.
- Joomla logs: `<webroot>/administrator/logs/`.
- Xdebug launch configs (VS Code, PHP Debug) live in `<webroot>/.vscode/launch.json` per Joomla version.
- `~/container/sitemap-install-test` uses the same ports, without source mounts. It is for installing built zips
  (fresh install + update from the previous release). Only one of the two stacks can run at a time.

## Build & release

- Build: `dev/build.sh X.Y.Z` (from the repo root). It runs Phing 3 in a podman container
  (`dev/build/Containerfile`, PHP 8.3 CLI, pinned Phing version, image `localhost/schuweb-phing:<ver>` built on first use).
  It also works for the plugin repos: `../SchuWeb-Sitemap/dev/build.sh X.Y.Z` from inside a plugin repo.
  Output: `~/Git/packages/SchuWeb_Sitemap/pkg_schuweb_sitemap_X.Y.Z_<YYYYMMDD>.zip`.
  It warns if `__BUMP_VERSION__` is still present. Test builds: `X.Y.Z-test1` (an update test needs a version
  higher than the last release, Joomla refuses a downgrade; `0.0.0` only works for a fresh install). Delete the zip
  afterwards.
- Branches: no `next` branch. Each change gets its own branch off `main` (`feature/<topic>`, `fix/<topic>`), a PR
  (`gh pr create`, QA runs in Actions) and is then fast-forwarded into `main`: if `main` moved, `git rebase -S main`
  and force-push the branch; then `git push origin <branch>:main` (admin bypass of the protection, GitHub marks the PR
  merged) and delete the branch. Don't use the GitHub merge buttons: rebase merge drops the GPG signatures, the others
  add merge/squash commits. `main` is protected (PR required, linear history); same workflow in the plugin repos.
  Releases: branch `release/X.Y.Z`, tag `X.Y.Z` on its head, fast-forward into `main` only after the GitHub release
  is published, because the update feeds are served from `main`. `master` is legacy, leave it alone.
- Before building: replace all `__BUMP_VERSION__` with `X.Y.Z` (`grep -rn __BUMP_VERSION__ src`).
- Release commit ("update update.xml and changelog for X.Y.Z"):
  - `changelog.xml`: new `<changelog>` block at the top.
  - `update.xml`: bump version, infourl, download URL
    `https://github.com/svanschu/SchuWeb-Sitemap/releases/download/X.Y.Z/pkg_schuweb_sitemap_X.Y.Z_<YYYYMMDD>.zip`
    and `<sha512>` of the built zip in the targetplatform blocks 6 and 5 (the one for 4 stays at 5.3.4).
- Before release: install test + update test from previous version in `sitemap-install-test`, JED checker.
  Released zips are archived in `~/Dokumente/SchuWebExt/releases/schuweb_sitemap/`.
  `dev/install-test.sh <new zip> [<old zip>]` does the install and update test (needs the running install-test stack;
  for a plugin repo: `-b <core zip> <new plugin zip> <old plugin zip>`). Per Joomla version it does a fresh install
  with `dev/test.sh`, then installs the old zip, creates a sitemap through the edit form, updates to the new zip and
  checks the stored data, edit form, HTML sitemap, XML files, `dev/test.sh` and the logs. `-k` keeps the saved pages.
  `dev/install-test.sh -i [-v N] <zip>...` only installs zips (e.g. third-party components, they stay installed).
- `dev/release-check.sh X.Y.Z` runs all pre-release checks in one go and stops at the first failure: `dev/qa.sh`,
  `dev/test.sh` (dev stack), build `X.Y.Z-test1`, switch to the install-test stack, `dev/install-test.sh`, JED checker,
  then stops those stacks, starts the dev stack again (if it ran before) and deletes the test zip. It changes no source.
  From a plugin repo: `../SchuWeb-Sitemap/dev/release-check.sh [-c <core zip>] X.Y.Z` (full `dev/qa.sh`, core
  `dev/test.sh`, install test on top of the core zip, default = last core release). `/schuweb-release all` releases the core and all
  changed plugins in one run, each with its own version.

## Dependency watch

`dev/deps-watch.php` (config `dev/deps-watch.json`) checks the release feeds of Joomla, Ignite Gallery, DPCalendar,
Kunena, Weblinks and Zoo. Weekly in Actions (`deps-watch.yml`): a release newer than `known` (at the `notify` level)
opens an issue "Dependency: <name> <series>" (label `dependency`, assigned to the owner, so GitHub mails it); an issue
with the same title is never opened twice. An unreadable source fails the run. Run it locally with
`php dev/deps-watch.php`. After adapting a plugin to a new release: raise `known` in the JSON and close the issue.

## Verifying changes

Static checks: `dev/qa.sh` (podman, no running dev stack needed). Same checks run in GitHub Actions
(`.github/workflows/qa.yml`, native mode `QA_NATIVE=1`):
- `dev/qa.sh lint` – `php -l` with PHP 8.1 … 8.5
- `dev/qa.sh compat` – PHPCompatibility (`phpcs.xml.dist`, testVersion 8.1-)
- `dev/qa.sh phpstan [5|6]` – PHPStan level 3 + deprecation rules against a pristine Joomla 5 / 6 release
  (downloaded to `~/.cache/schuweb-qa`).
- Plugin repos: `../SchuWeb-Sitemap/dev/qa.sh` from the plugin repo uses the core's tools and settings plus the
  plugin's `qa/phpstan.neon` (folders of its component, scanned from the dev web root of each Joomla major;
  a major without the component is skipped) and `qa/phpstan-baseline-j{5,6}.neon`.
- Existing findings live in `dev/qa/phpstan-baseline-j{5,6}.neon`. New code must not add entries.
  After fixing a baseline entry run `dev/qa.sh baseline` and commit the smaller baseline.
- Config: `phpstan.neon.dist` (shared) + `dev/qa/phpstan-j{5,6}.neon`; tools pinned in `composer.lock`.

Integration test: `dev/test.sh` (needs the running dev stack, J5 and J6; runs from the host via HTTP + DB port):
- Applies `tests/integration/fixture.sql` (ids 9000-9099: menu `swtest`, articles, newsfeeds, sitemaps 9000 `swtest`
  with default options, 9001 `swtest-dedup` with duplicate removal and 9002 `swtest-large` with 1,005 articles (ids
  990000-991004) for the split news sitemap, scheduler tasks, a temporary super user with a
  random password), writes the XML twice (webcron as guest, backend toolbar as super user), reads the HTML
  sitemaps as guest and as logged-in user (`*.user.html.txt`), checks PHP messages,
  well-formedness, duplicates, absolute URLs and new log entries, compares the normalised output with
  `tests/integration/expected/` and removes the data again (`cleanup.sql`).
- One expectation for J5 and J6. `-v 6` one version, `-k` keep the data (prints the admin login), `-c` remove it,
  `-a` write the current output as expected – then review the diff by hand before committing it.
- Plugin repos have their own test in `tests/integration/` (`test.conf`, `fixture.sql`, `cleanup.sql`, `expected/`,
  optional `expected-j<N>/` per Joomla version): `../SchuWeb-Sitemap/dev/test.sh -p .` from the plugin repo, J5/J6.
  Ids 9100-9199 (Weblinks 9100-9119, Kunena 9120-, DPCalendar 9140-, Zoo 9160-, Ignite 9180-). The fixture creates
  its own component content and removes it again; the hand-made CLAUDE TEST data on the dev sites is not touched.
  A known difference of one round goes into `expected[-j<N>]/<round>/` (`webcron`/`backend`), with a `README.md` saying why. A difference that depends on the
  component version (not on Joomla) goes into `expected-<variant>/`, selected by a `VARIANT_SQL` query in `test.conf`
  (Ignite: `ig5` / `ig6`). Files (e.g. Ignite originals)
  live in `tests/integration/webroot/`, are copied into the web root and removed via `WEBROOT_CLEAN` in `test.conf`.
  `-a` also compares the backend round with the written files: check it for such differences.
- **Every bug fix in the sitemap output gets a case in `fixture.sql`** (comment: what it guards) and the reviewed
  expected files. Check that the case fails without the fix (`git stash`, run, `git stash pop`).
- Cases are only meaningful if nothing else produces the same URL: "remove duplicate menu items" drops every item
  with the same option/view/id, so give each case its own target.
- After template or layout changes also look at the HTML sitemap in the browser; the test only reads links.
