<?php
/**
 * @version     sw.build.version
 * @copyright   Copyright (C) 2026 - 2027 Sven Schultschik. All rights reserved
 * @license     GPL-3.0-or-later
 * @author      Sven Schultschik (extensions@schultschik.de)
 * @link        extensions.schultschik.de
 */

namespace SchuWeb\Component\Sitemap\Site\Helper;

\defined('_JEXEC') or die;

use Joomla\CMS\Application\SiteApplication;
use Joomla\CMS\Factory;
use Joomla\CMS\Router\Route;

/**
 * Builds the URLs of the sitemap
 *
 * @since  __BUMP_VERSION__
 */
abstract class RouteHelper
{
    /**
     * Route::link() for the site with the same result in the site and in the administrator application.
     *
     * Component routers (e.g. Kunena, Ignite Gallery) ask Factory::getApplication() for the menu. In the
     * backend that is the administrator menu, where they don't find the menu item and build another path.
     * So the site application is the global one while the URL is built.
     *
     * @param   string  $url       The internal URL
     * @param   bool    $xhtml     Replace & by &amp;
     * @param   int     $tls       One of the Route::TLS_* constants
     * @param   bool    $absolute  Return an absolute URL
     *
     * @return  string
     *
     * @throws  \Exception
     * @since   __BUMP_VERSION__
     */
    public static function link(string $url, bool $xhtml = true, int $tls = Route::TLS_IGNORE, bool $absolute = false): string
    {
        $app = Factory::getApplication();

        if ($app instanceof SiteApplication) {
            return Route::link('site', $url, $xhtml, $tls, $absolute);
        }

        /** @var SiteApplication $site */
        $site = Factory::getContainer()->get(SiteApplication::class);

        // It was not started by a request, so it has neither a language nor a user
        if (!$site->getLanguage()) {
            $site->loadLanguage($app->getLanguage());
        }

        if (!$site->getIdentity()) {
            $site->loadIdentity();
        }

        Factory::$application = $site;

        try {
            return Route::link('site', $url, $xhtml, $tls, $absolute);
        } finally {
            Factory::$application = $app;
        }
    }
}
