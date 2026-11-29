<?php

/**
 * Constants Joomla defines at runtime, so PHPStan knows them.
 * Only used by PHPStan (dev/qa.sh), not part of the extension package.
 */

\define('_JEXEC', 1);
\define('JVERSION', '6.0.0');
\define('JPATH_ROOT', '/joomla');
\define('JPATH_BASE', JPATH_ROOT);
\define('JPATH_SITE', JPATH_ROOT);
\define('JPATH_ADMINISTRATOR', JPATH_ROOT . '/administrator');
\define('JPATH_LIBRARIES', JPATH_ROOT . '/libraries');
\define('JPATH_PLUGINS', JPATH_ROOT . '/plugins');
\define('JPATH_CACHE', JPATH_ROOT . '/cache');
\define('JPATH_COMPONENT', JPATH_ROOT . '/components/com_schuweb_sitemap');
\define('JPATH_COMPONENT_ADMINISTRATOR', JPATH_ADMINISTRATOR . '/components/com_schuweb_sitemap');
\define('JPATH_COMPONENT_SITE', JPATH_COMPONENT);

