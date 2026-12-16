<?php

/**
 * Watches the third-party software the SchuWeb Sitemap extensions depend on (Joomla, Ignite Gallery, ...)
 * and reports releases newer than the version the extensions were adapted to (dev/deps-watch.json).
 *
 * Usage (from the repo root):
 *   php dev/deps-watch.php            # print the status of every dependency
 *   php dev/deps-watch.php --issues   # also open a GitHub issue per new release (needs gh, GH_TOKEN in CI)
 *
 * One issue per release series ("Dependency: Ignite Gallery 6.1"), labelled "dependency" and assigned to
 * DEPS_ASSIGNEE: GitHub mails the assignee. An issue with the same title (open or closed) is never opened again.
 * A source that cannot be read or parsed makes the script exit with 1, so the workflow fails and GitHub mails that too.
 *
 * GitHub API requests use GH_TOKEN / GITHUB_TOKEN if set (rate limit).
 */

const CONFIG = __DIR__ . '/deps-watch.json';
const LEVELS = ['major' => 1, 'minor' => 2, 'patch' => 3];

$createIssues = in_array('--issues', $argv, true);
$config       = json_decode((string) file_get_contents(CONFIG), true, 512, JSON_THROW_ON_ERROR);
$errors       = 0;
$found        = [];

foreach ($config['deps'] as $dep) {
    try {
        $versions = fetchVersions($dep['source']);
    } catch (RuntimeException $e) {
        fwrite(STDERR, sprintf("ERROR  %-15s %s\n", $dep['name'], $e->getMessage()));
        $errors++;
        continue;
    }

    usort($versions, 'version_compare');
    $latest = end($versions);
    $parts  = LEVELS[$dep['notify']] ?? throw new RuntimeException("unknown notify level in {$dep['name']}");
    $series = series($latest, $parts);
    $known  = series($dep['known'], $parts);
    $new    = version_compare($series, $known, '>');

    printf("%-6s %-15s latest %-10s known %-6s (notify: %s)\n", $new ? 'NEW' : 'ok', $dep['name'], $latest, $dep['known'], $dep['notify']);

    if ($new) {
        $found[] = [$dep, $latest, $series];
    }
}

if ($createIssues) {
    foreach ($found as [$dep, $latest, $series]) {
        openIssue($dep, $latest, $series);
    }
}

exit($errors ? 1 : 0);

/**
 * All stable versions a source offers.
 *
 * @return string[]
 */
function fetchVersions(array $source): array
{
    switch ($source['type']) {
        case 'github':
            $data = json_decode(fetch("https://api.github.com/repos/{$source['repo']}/releases?per_page=50", true), true);
            if (!is_array($data)) {
                throw new RuntimeException('no JSON from the GitHub API');
            }
            $versions = array_map(
                fn ($r) => ltrim($r['tag_name'], 'v'),
                array_filter($data, fn ($r) => !$r['prerelease'] && !$r['draft'])
            );
            break;

        case 'updatexml':
            $xml = @simplexml_load_string(fetch($source['url']));
            if ($xml === false) {
                throw new RuntimeException('not an XML update feed: ' . $source['url']);
            }
            $versions = [];
            foreach ($xml->update as $update) {
                $tag = (string) ($update->tags->tag ?? 'stable');
                if ($tag === 'stable' || $tag === '') {
                    $versions[] = trim((string) $update->version);
                }
            }
            break;

        case 'html':
            preg_match_all('#' . str_replace('#', '\#', $source['pattern']) . '#i', fetch($source['url']), $m);
            $versions = $m[1];
            break;

        default:
            throw new RuntimeException("unknown source type {$source['type']}");
    }

    // only plain release numbers: no -beta, -rc, ...
    $versions = array_values(array_filter($versions, fn ($v) => preg_match('/^\d+(\.\d+){0,3}$/', $v)));
    if (!$versions) {
        throw new RuntimeException('no version found (source changed?)');
    }

    return $versions;
}

function fetch(string $url, bool $github = false): string
{
    $headers = ['User-Agent: schuweb-sitemap-deps-watch'];
    $token   = getenv('GH_TOKEN') ?: getenv('GITHUB_TOKEN');
    if ($github && $token) {
        $headers[] = 'Authorization: Bearer ' . $token;
    }
    $ctx  = stream_context_create(['http' => ['header' => $headers, 'timeout' => 30, 'ignore_errors' => true]]);
    $body = @file_get_contents($url, false, $ctx);
    $code = 0;
    // after redirects the last status line counts
    foreach ($http_response_header ?? [] as $line) {
        if (preg_match('#^HTTP/\S+\s(\d{3})#', $line, $m)) {
            $code = (int) $m[1];
        }
    }
    if ($body === false || $code !== 200) {
        throw new RuntimeException("HTTP $code for $url");
    }

    return $body;
}

/** "6.2.1" -> "6.2" for minor, "6" for major; missing parts count as 0 */
function series(string $version, int $parts): string
{
    $v = array_pad(explode('.', $version), $parts, '0');

    return implode('.', array_slice($v, 0, $parts));
}

function openIssue(array $dep, string $latest, string $series): void
{
    $title = "Dependency: {$dep['name']} {$series}" . ($dep['notify'] === 'major' ? '.x' : '');

    $existing = json_decode(gh(['issue', 'list', '--state', 'all', '--label', 'dependency', '--limit', '200', '--json', 'title']), true) ?: [];
    if (in_array($title, array_column($existing, 'title'), true)) {
        echo "issue exists: $title\n";

        return;
    }

    $source = $dep['source'];
    $link   = $dep['changelog'] ?? ($source['type'] === 'github'
        ? "https://github.com/{$source['repo']}/releases/tag/$latest"
        : $source['url']);

    $body = <<<MD
        **{$dep['name']} {$latest}** is out. The extensions were last adapted to **{$dep['known']}**.

        - Affects: {$dep['affects']}
        - Release notes / changelog: {$link}

        To do:
        - [ ] Read the changelog for API changes (events, classes, database tables, routing)
        - [ ] Install {$dep['name']} {$latest} on the dev sites and run the integration test of the affected repo
        - [ ] Raise `known` in `dev/deps-watch.json` to {$series} and close this issue

        _Opened by `.github/workflows/deps-watch.yml`._
        MD;

    gh(['label', 'create', 'dependency', '--color', 'BFD4F2', '--description', 'New release of a third-party dependency', '--force']);
    $args = ['issue', 'create', '--title', $title, '--body', $body, '--label', 'dependency'];
    if ($assignee = getenv('DEPS_ASSIGNEE')) {
        array_push($args, '--assignee', $assignee);
    }
    echo gh($args);
}

function gh(array $args): string
{
    $cmd = 'gh ' . implode(' ', array_map('escapeshellarg', $args));
    exec($cmd . ' 2>&1', $out, $rc);
    if ($rc !== 0) {
        fwrite(STDERR, "gh failed ($rc): " . implode("\n", $out) . "\n");
        exit(1);
    }

    return implode("\n", $out) . "\n";
}
