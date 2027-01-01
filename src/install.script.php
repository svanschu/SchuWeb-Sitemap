<?php
/**
 * @version     sw.build.version
 * @copyright   Copyright (C) 2019 - 2025 Sven Schultschik. All rights reserved
 * @license     GPL-3.0-or-later
 * @author      Sven Schultschik (extensions@schultschik.de)
 * @link        extensions.schultschik.de
 */

use Joomla\CMS\Factory;
use Joomla\CMS\Installer\Installer;
use Joomla\CMS\Installer\InstallerScript;
use Joomla\CMS\Language\Text;
use Joomla\Database\DatabaseDriver;
use Joomla\Database\DatabaseInterface;

defined('_JEXEC') or die('Restricted access');

/**
 *
 * @copyright   Copyright (C) 2019 - 2022 Sven Schultschik. All rights reserved
 *              reserved.
 * @license     GNU General Public License version 2 or later; see LICENSE.txt
 *
 * @since
 */
class pkg_schuweb_sitemapInstallerScript extends InstallerScript
{

    /**
     * Extension script constructor.
     *
     * @since   4.0.0
     */
    public function __construct()
    {
        // Define the minumum versions to be supported.
        $this->minimumJoomla = '5.0';
        $this->minimumPhp    = '8.1';
    }

    /**
     * Runs right after any installation action is performed on the component.
     *
     * @param   string     $type    - Type of PostFlight action. Possible values
     *                              are:
     *                              - * install
     *                              - * update
     *                              - * discover_install
     * @param   \stdClass  $parent  - Parent object calling object.
     *
     * @return void
     *
     * @throws \Exception
     * @since       __DEPLOY_VERSION__
     */
    public function postflight($type, $parent)
    {
        if ($type == "update")
            $this->upgradeJ3J4();

        if ($type !== 'uninstall') {
            $this->removeOldUpdateSites();
            $this->warnAboutLegacyPlugins();
        }

        if ($type != "install") {
            return;
        }

        // Which components are installed?
        $extensions = self::getExtensionsList();

        /** @var DatabaseDriver $db */
        $db = Factory::getContainer()->get(DatabaseInterface::class);

        // Activate the fitting plugins
        foreach ($extensions as $extension) {
            $query = $db->getQuery(true);

            $fields = array(
                $db->quoteName('enabled') . '= 1',
            );

            $conditions = array(
                $db->quoteName('extension_id') . '=' . (int) $extension->plugin_id,
            );

            $query->update($db->quoteName('#__extensions'))
                ->set($fields)
                ->where($conditions);


            $db->setQuery($query);

            if (!$db->execute()) {
                Factory::getApplication()->enqueueMessage(Text::_('SCHUWEB_SITEMAP_ACTIVATE_PLUGIN_FAILED'), 'error');
            }
        }
    }

    /**
     * Returns a list of installed components, where SchuWeb sitemap has the fitting (disabled) plugin installed.
     * plugin_id is the extension_id of that plugin.
     *
     * @return mixed
     *
     * @since
     */
    public static function getExtensionsList()
    {
        /** @var DatabaseDriver $db */
        $db = Factory::getContainer()->get(DatabaseInterface::class);

        $query = $db->getQuery(true);

        $query->select('e.*, p.extension_id AS plugin_id')
            ->from($db->quoteName('#__extensions') . 'AS e')
            ->join('INNER', '#__extensions AS p ON SUBSTRING(e.element,5)=p.element and p.enabled=0 and p.type=\'plugin\' and p.folder=\'schuweb_sitemap\'')
            ->where('e.type=\'component\' and e.enabled=1');

        $db->setQuery($query);
        return $db->loadObjectList();
    }

    /**
     * This method should handle the steps if some has upgrade from J3 to J4
     *
     * @since 3.4.0
     */
    private function upgradeJ3J4()
    {
        $errMessages = array();

        $unsupported = array('com_sobipro', 'com_virtuemart');
        foreach ($unsupported as $componentName) {
            /** @var DatabaseDriver $db */
            $db = Factory::getContainer()->get(DatabaseInterface::class);

            $query = $db->getQuery(true);

            $query->select('*')
                ->from($db->qn('#__extensions'))
                ->where($db->qn('element') . '=' . $db->q($componentName))
                ->where($db->qn('folder') . '=' . $db->q('schuweb_sitemap'));

            $db->setQuery($query);
            $extension = $db->loadObject();

            if (!is_null($extension)) {
                $manifest = json_decode($extension->manifest_cache);

                if (!is_null($manifest)) {
                    if (version_compare($manifest->version, '3.4.0', 'lt')) {
                        $installer = Installer::getInstance();
                        if (!$installer->uninstall('plugin', $extension->extension_id))
                            $errMessages[] = Text::sprintf('COM_SCHUWEB_SITEMAP_POSTFLIGHT_PLUGIN_UNINSTALL_ERR', $componentName);
                    }
                } else {
                    $errMessages[] = Text::sprintf('COM_SCHUWEB_SITEMAP_POSTFLIGHT_PLUGIN_UNINSTALL_MANIFEST_ERR', $componentName);
                }
            }
        }

        $this->printError($errMessages);
    }

    /**
     * Remove the update sites of former versions. Joomla keeps them next to the current one, and its
     * pre-update check then reports the outdated entries found there.
     *
     * @return  void
     *
     * @since   __BUMP_VERSION__
     */
    private function removeOldUpdateSites(): void
    {
        $base    = 'https://raw.githubusercontent.com/svanschu/SchuWeb-Sitemap/master/';
        $old     = [$base . 'update/schuweb_sitemap.xml', $base . 'xmap-update.xml'];
        $element = 'pkg_schuweb_sitemap';

        $db    = Factory::getContainer()->get(DatabaseInterface::class);
        $query = $db->getQuery(true)
            ->select($db->quoteName('s.update_site_id'))
            ->from($db->quoteName('#__update_sites', 's'))
            ->join(
                'INNER',
                $db->quoteName('#__update_sites_extensions', 'x'),
                $db->quoteName('x.update_site_id') . ' = ' . $db->quoteName('s.update_site_id')
            )
            ->join(
                'INNER',
                $db->quoteName('#__extensions', 'e'),
                $db->quoteName('e.extension_id') . ' = ' . $db->quoteName('x.extension_id')
            )
            ->where($db->quoteName('e.element') . ' = :element')
            ->where('TRIM(' . $db->quoteName('s.location') . ') IN (' . implode(',', $db->quote($old)) . ')')
            ->bind(':element', $element);

        $ids = array_map('intval', $db->setQuery($query)->loadColumn());

        if (!$ids) {
            return;
        }

        foreach (['#__updates', '#__update_sites_extensions', '#__update_sites'] as $table) {
            $query = $db->getQuery(true)
                ->delete($db->quoteName($table))
                ->whereIn($db->quoteName('update_site_id'), $ids);
            $db->setQuery($query)->execute();
        }
    }

    /**
     * Name the enabled sitemap plugins that still use the static interface removed in version 6. Without
     * an update of the plugin their content is missing in the sitemap.
     *
     * @return  void
     *
     * @since   __BUMP_VERSION__
     */
    private function warnAboutLegacyPlugins(): void
    {
        $db    = Factory::getContainer()->get(DatabaseInterface::class);
        $query = $db->getQuery(true)
            ->select($db->quoteName('element'))
            ->from($db->quoteName('#__extensions'))
            ->where($db->quoteName('type') . ' = ' . $db->quote('plugin'))
            ->where($db->quoteName('folder') . ' = ' . $db->quote('schuweb_sitemap'))
            ->where($db->quoteName('enabled') . ' = 1');

        $legacy = [];

        foreach ($db->setQuery($query)->loadColumn() as $element) {
            $path = JPATH_PLUGINS . '/schuweb_sitemap/' . $element . '/';
            $file = $path . $element . '.php';

            if (
                !is_file($path . 'services/provider.php') && is_file($file)
                && preg_match('/^\s*(?:abstract\s+|final\s+)?class\s+schuweb_sitemap_/im', (string) file_get_contents($file))
            ) {
                $legacy[] = $element;
            }
        }

        if ($legacy) {
            Factory::getApplication()->enqueueMessage(
                Text::sprintf('SCHUWEB_SITEMAP_LEGACY_PLUGINS', implode(', ', $legacy)),
                'warning'
            );
        }
    }

    private function printError($messages)
    {
        if (empty($messages))
            return;

        echo '<div class="alert alert-error">';
        foreach ($messages as $message) {
            echo '<p>' . $message . '</p>';
        }
        echo '</div>';
    }
}
