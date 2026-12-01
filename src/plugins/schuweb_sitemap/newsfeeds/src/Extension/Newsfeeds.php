<?php
/**
 * @version     sw.build.version
 * @copyright   Copyright (C) 2019 - 2025 Sven Schultschik. All rights reserved
 * @license     GPL-3.0-or-later
 * @author      Sven Schultschik (extensions@schultschik.de)
 * @link        extensions.schultschik.de
 */

namespace SchuWeb\Plugin\SchuWeb_Sitemap\Newsfeeds\Extension;

defined('_JEXEC') or die;

use Joomla\CMS\Factory;
use Joomla\Registry\Registry;
use Joomla\Utilities\ArrayHelper;
use Joomla\Component\Newsfeeds\Site\Helper\RouteHelper;
use Joomla\CMS\Plugin\CMSPlugin;
use Joomla\Event\SubscriberInterface;
use SchuWeb\Component\Sitemap\Site\Event\MenuItemPrepareEvent;
use SchuWeb\Component\Sitemap\Site\Event\TreePrepareEvent;
use Joomla\Database\DatabaseDriver;
use Joomla\Database\DatabaseInterface;
use Joomla\Database\ParameterType;

class Newsfeeds extends CMSPlugin implements SubscriberInterface
{
    /**
     * @since 5.2.0
     */
    public static function getSubscribedEvents(): array
    {
        return [
            'onGetMenus' => 'onGetMenus',
            'onGetTree'  => 'onGetTree',
        ];
    }

    /**
     * This function is called before a menu item is printed.
     * We use it to set the proper uniqueid for the item and
     * indicate whether the node is expandible or not
     * 
     * @param   MenuItemPrepareEvent  Event object
     *
     * @return void
     * @since  5.2.0
     */
    public function onGetMenus(MenuItemPrepareEvent $event)
    {
        $menu_item = $event->getMenuItem();

        $newsfeed_query = parse_url($menu_item->link);
        if (!isset($newsfeed_query['query'])) {
            return;
        }

        parse_str(html_entity_decode($newsfeed_query['query']), $newsfeed_vars);
        $view = ArrayHelper::getValue($newsfeed_vars, 'view', '');
        switch ($view) {
            case 'newsfeed':
                $id = intval(ArrayHelper::getValue($newsfeed_vars, 'id', 0));
                if ($id) {
                    $menu_item->uid        = "com_newsfeedsi{$id}";
                    $menu_item->expandible = false;
                }
                break;
            case 'categories':
                $menu_item->uid = 'com_newsfeedscategories';
                $menu_item->expandible = true;
                break;
            case 'category':
                $catid = intval(ArrayHelper::getValue($newsfeed_vars, 'id', 0));
                $menu_item->uid = "com_newsfeedsc{$catid}";
                $menu_item->expandible = true;
                break;
        }
    }

    /**
     * Expands a com_content menu item
     *
     * @param   TreePrepareEvent  Event object
     *
     * @return void
     * @since  5.2.0
     */
    public function onGetTree(TreePrepareEvent $event)
    {
        //static function getTree(&$sitemap, &$parent, &$params)

        $sitemap = $event->getSitemap();
        $parent  = $event->getNode();

        if ($parent->option != "com_newsfeeds")
            return null;

        //Image sitemap does not make sense for newsfeeds
        if ($sitemap->isImagesitemap())
            return null;

        // A news sitemap is for news articles only, a newsfeed page lists external feed items
        if ($sitemap->isNewssitemap()) {
            return;
        }

        $newsfeed_query = parse_url($parent->link);
        parse_str(html_entity_decode($newsfeed_query['query']), $newsfeed_vars);
        $view = ArrayHelper::getValue($newsfeed_vars, 'view', 0);

        switch ($view) {
            case 'category':
                $catid = intval(ArrayHelper::getValue($newsfeed_vars, 'id', 0));
                break;
            case 'categories':
                $catid = 0;
                break;
            default: // Only expand category menu items
                return;
        }

        $include_newsfeeds           = ArrayHelper::getValue($this->params, 'include_newsfeeds', 1);
        $include_newsfeeds           = $include_newsfeeds == 1
            || ($include_newsfeeds == 2 && $sitemap->isXmlsitemap())
            || ($include_newsfeeds == 3 && !$sitemap->isXmlsitemap());
        $params['include_newsfeeds'] = $include_newsfeeds;

        $priority   = ArrayHelper::getValue($params, 'cat_priority', $parent->priority);
        $changefreq = ArrayHelper::getValue($params, 'cat_changefreq', $parent->changefreq);
        if ($priority == '-1')
            $priority = $parent->priority;
        if ($changefreq == '-1')
            $changefreq = $parent->changefreq;

        $params['cat_priority']   = $priority;
        $params['cat_changefreq'] = $changefreq;

        $priority   = ArrayHelper::getValue($params, 'newsfeed_priority', $parent->priority);
        $changefreq = ArrayHelper::getValue($params, 'newsfeed_changefreq', $parent->changefreq);
        if ($priority == '-1')
            $priority = $parent->priority;

        if ($changefreq == '-1')
            $changefreq = $parent->changefreq;

        $params['newsfeed_priority']   = $priority;
        $params['newsfeed_changefreq'] = $changefreq;

        // The XML sitemap is public: only public view levels, independent of the user
        // who creates the file (e.g. an admin in the backend)
        $user = Factory::getApplication()->getIdentity();
        if ($sitemap->isXmlsitemap() || is_null($user)) {
            $params['groups'] = [1, 5];
        } else {
            $params['groups'] = $user->getAuthorisedViewLevels();
        }
        $params['language_filter'] = $sitemap->isLanguageFilter();
        $params['language']        = Factory::getApplication()->getLanguage()->getTag();

        $options               = [];
        $options['countItems'] = false;
        $options['catid']      = rand();
        // Access is checked below with the view levels of the sitemap, not of the current user
        $options['access']     = false;
        $categories            = Factory::getApplication()->bootComponent('Newsfeeds')->getCategory($options);
        $category              = $categories->get($catid ?: 'root', true);

        self::getCategoryTree($sitemap, $parent, $params, $category);
    }

    private static function getCategoryTree(&$sitemap, &$parent, &$params, &$category)
    {
        $children = $category->getChildren();

        foreach ($children as $cat) {
            if (!in_array((int) $cat->access, $params['groups'])) {
                continue;
            }

            $node             = new \stdClass;
            $node->id         = $parent->id;
            $id               = $node->uid = $parent->uid . 'c' . $cat->id;
            $node->name       = $cat->title;
            $node->link       = RouteHelper::getCategoryRoute($cat->id, $cat->language);
            $node->priority   = $params['cat_priority'];
            $node->changefreq = $params['cat_changefreq'];
            $node->browserNav = $parent->browserNav;

            $node->modified = $cat->modified_time;

            $node->expandible = true;

            if (!isset($parent->subnodes))
                $parent->subnodes = new \stdClass();

            $node->params = &$parent->params;

            $parent->subnodes->$id = $node;


            self::getCategoryTree($sitemap, $parent->subnodes->$id, $params, $cat);

        }

        if ($params['include_newsfeeds']) {
            /** @var DatabaseDriver $db */
            $db    = Factory::getContainer()->get(DatabaseInterface::class);
            $query = $db->getQuery(true);
            $now   = Factory::getDate()->toSql();
            $query->select(
                array(
                    $db->qn('id'),
                    $db->qn('name'),
                    $db->qn('alias'),
                    $db->qn('language'),
                    $db->qn('params'),
                    $db->qn('modified')
                )
            )
                ->from($db->qn('#__newsfeeds'))
                ->setLimit(ArrayHelper::getValue($params, 'max_newsfeeds', null, 'INT'))
                ->order($db->escape('ordering') . ' ' . $db->escape('ASC'))
                ->where($db->qn('catid') . ' = ' . (int) $category->id)
                ->where($db->qn('published') . ' = 1')
                ->whereIn($db->qn('access'), array_map('intval', $params['groups']))
                ->where('(' . $db->qn('publish_up') . ' IS NULL OR ' . $db->qn('publish_up') . ' <= :nowUp)')
                ->where('(' . $db->qn('publish_down') . ' IS NULL OR ' . $db->qn('publish_down') . ' >= :nowDown)')
                ->bind(':nowUp', $now)
                ->bind(':nowDown', $now);

            if ($params['language_filter']) {
                $query->whereIn($db->qn('language'), [$params['language'], '*'], ParameterType::STRING);
            }

            $db->setQuery($query);

            $newsfeeds = $db->loadObjectList();

            foreach ($newsfeeds as $newsfeed) {
                $item_params = new Registry;
                $item_params->loadString($newsfeed->params);

                $node       = new \stdClass;
                $node->id   = $parent->id;
                $id         = $node->uid = $parent->uid . 'i' . $newsfeed->id;
                $node->name = $newsfeed->name;

                $node->browserNav = $parent->browserNav;

                // Link the Joomla page showing the feed, not the external feed itself: a sitemap may
                // only contain URLs of this site, and a feed is no HTML page
                $node->link       = RouteHelper::getNewsfeedRoute(
                    $newsfeed->id . ':' . $newsfeed->alias,
                    $category->id,
                    $newsfeed->language
                );
                $node->priority   = $params['newsfeed_priority'];
                $node->changefreq = $params['newsfeed_changefreq'];

                $node->modified = $newsfeed->modified;

                $node->expandible = false;

                if (!isset($parent->subnodes))
                    $parent->subnodes = new \stdClass();

                $parent->subnodes->$id = $node;
            }
        }
    }
}