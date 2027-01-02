<?php

/**
 * Turns a generated sitemap into a stable text form that can be compared with the expected file.
 * Dates (lastmod, news publication date) are left out, the site URL is replaced with {BASE}.
 *
 * Usage: php normalize.php xml|html|heading <file> <base url>
 *   heading: only the page heading (h1) of an HTML sitemap, or "(none)"
 *
 * Part of the integration test (dev/test.sh), not of the extension package.
 */

if ($argc !== 4 || !in_array($argv[1], ['xml', 'html', 'heading'], true)) {
    fwrite(STDERR, "usage: php normalize.php xml|html|heading <file> <base url>\n");
    exit(2);
}

[, $mode, $file, $base] = $argv;
$base = rtrim($base, '/');

$content = file_get_contents($file);
if ($content === false) {
    fwrite(STDERR, "cannot read $file\n");
    exit(2);
}

$url = static fn (string $u): string => str_replace($base, '{BASE}', trim($u));
$text = static fn (string $t): string => preg_replace('/\s+/u', ' ', trim($t));

$out = [];

if ($mode === 'xml') {
    $doc = new DOMDocument();
    if (!@$doc->loadXML($content)) {
        fwrite(STDERR, "$file is not well-formed XML\n");
        exit(1);
    }
    $xp = new DOMXPath($doc);
    $xp->registerNamespace('s', 'http://www.sitemaps.org/schemas/sitemap/0.9');
    $xp->registerNamespace('image', 'http://www.google.com/schemas/sitemap-image/1.1');
    $xp->registerNamespace('news', 'http://www.google.com/schemas/sitemap-news/0.9');

    // sitemap index of a large sitemap
    foreach ($xp->query('/s:sitemapindex/s:sitemap/s:loc') as $node) {
        $out[] = 'sitemap: ' . $url($node->textContent);
    }

    foreach ($xp->query('/s:urlset/s:url') as $node) {
        $line = $url($xp->evaluate('string(s:loc)', $node));
        foreach (['changefreq', 'priority'] as $f) {
            $v = $xp->evaluate("string(s:$f)", $node);
            if ($v !== '') {
                $line .= " | $f=$v";
            }
        }
        $out[] = $line;
        foreach ($xp->query('image:image/image:loc', $node) as $img) {
            $out[] = '    image: ' . $url($img->textContent);
        }
        foreach ($xp->query('news:news', $node) as $news) {
            $out[] = '    news: ' . $text($xp->evaluate('string(news:title)', $news))
                . ' | name=' . $xp->evaluate('string(news:publication/news:name)', $news)
                . ' | language=' . $xp->evaluate('string(news:publication/news:language)', $news);
        }
    }
} else {
    $doc = new DOMDocument();
    @$doc->loadHTML('<?xml encoding="UTF-8">' . $content);
    $xp = new DOMXPath($doc);
    $root = $xp->query('//div[@id="SchuWeb_Sitemap"]')->item(0);
    if (!$root) {
        fwrite(STDERR, "$file has no SchuWeb_Sitemap block\n");
        exit(1);
    }
    if ($mode === 'heading') {
        $h1 = $xp->query('.//h1', $root)->item(0);
        echo $h1 ? $text($h1->textContent) : '(none)', "\n";
        exit(0);
    }
    foreach ($xp->query('.//h2[contains(@class,"menutitle")] | .//a', $root) as $node) {
        if ($node->nodeName === 'h2') {
            $out[] = '# ' . $text($node->textContent);
            continue;
        }
        $href = $node->getAttribute('href');
        if (str_contains($href, 'extensions.schultschik.com')) {
            continue; // "Powered by" link
        }
        $depth = 0;
        for ($p = $node->parentNode; $p && $p !== $root; $p = $p->parentNode) {
            $depth += $p->nodeName === 'ul' ? 1 : 0;
        }
        $out[] = str_repeat('  ', max(0, $depth - 1)) . $text($node->textContent) . ' -> ' . $url($href);
    }
}

// Large sitemap: the number of lines and both ends are enough
if (count($out) > 500) {
    $out = [...array_slice($out, 0, 4), '... ' . count($out) . ' lines', ...array_slice($out, -4)];
}

echo implode("\n", $out), "\n";
