<?php

/**
 * Prints the url-encoded body a browser would submit for a form of a saved HTML page.
 * Used by dev/install-test.sh to save Joomla backend forms like a user would.
 *
 * Usage: php form-body.php <html file> <form id> [name=value ...]
 *   Only checked checkboxes / radios and the selected options are sent.
 *   name=value replaces all fields of that name, "name=" removes them.
 *
 * @version     sw.build.version
 * @copyright   Copyright (C) 2026 Sven Schultschik. All rights reserved
 * @license     GPL-3.0-or-later
 * @author      Sven Schultschik (extensions@schultschik.de)
 */

if ($argc < 3) {
    fwrite(STDERR, "usage: php form-body.php <html file> <form id> [name=value ...]\n");
    exit(2);
}

libxml_use_internal_errors(true);
$doc = new DOMDocument();
$doc->loadHTML(file_get_contents($argv[1]));
$xp   = new DOMXPath($doc);
$form = $xp->query('//form[@id="' . $argv[2] . '"]')->item(0);

if ($form === null) {
    fwrite(STDERR, "form '{$argv[2]}' not found in {$argv[1]}\n");
    exit(1);
}

$pairs = [];

foreach ($xp->query('.//input|.//select|.//textarea', $form) as $el) {
    $name = $el->getAttribute('name');

    if ($name === '' || $el->hasAttribute('disabled')) {
        continue;
    }

    if ($el->nodeName === 'input') {
        $type = strtolower($el->getAttribute('type') ?: 'text');

        if (in_array($type, ['submit', 'button', 'file', 'image', 'reset'], true)) {
            continue;
        }

        $toggle = in_array($type, ['checkbox', 'radio'], true);

        if ($toggle && !$el->hasAttribute('checked')) {
            continue;
        }

        $pairs[] = [$name, $el->hasAttribute('value') ? $el->getAttribute('value') : ($toggle ? 'on' : '')];
    } elseif ($el->nodeName === 'textarea') {
        $pairs[] = [$name, $el->textContent];
    } else {
        $options  = $xp->query('.//option', $el);
        $selected = [];

        foreach ($options as $option) {
            if ($option->hasAttribute('selected')) {
                $selected[] = $option;
            }
        }

        if (!$selected && !$el->hasAttribute('multiple') && $options->length) {
            $selected[] = $options->item(0);
        }

        foreach ($selected as $option) {
            $pairs[] = [$name, $option->hasAttribute('value') ? $option->getAttribute('value') : $option->textContent];
        }
    }
}

foreach (array_slice($argv, 3) as $override) {
    [$key, $value] = array_pad(explode('=', $override, 2), 2, '');
    $pairs         = array_values(array_filter($pairs, fn($p) => $p[0] !== $key));

    if ($value !== '') {
        $pairs[] = [$key, $value];
    }
}

echo implode('&', array_map(fn($p) => rawurlencode($p[0]) . '=' . rawurlencode($p[1]), $pairs));
