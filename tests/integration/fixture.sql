-- Test data for the SchuWeb Sitemap integration test (dev/test.sh).
-- All rows use ids 9000-9099 (and the articles 990000-991004 of the large news sitemap), the menu type 'swtest' and the sitemap alias 'swtest'.
-- dev/test.sh replaces #__ with the table prefix and @@BASE@@ with the site URL (no trailing slash).
-- dev/test.sh runs cleanup.sql right before this file, so it can be applied again at any time.
-- Each case says which behaviour it guards; "XML: no" = must not appear in the XML sitemap.

SET @now = UTC_TIMESTAMP();
SET @com_content   = (SELECT extension_id FROM #__extensions WHERE type = 'component' AND element = 'com_content');
SET @com_newsfeeds = (SELECT extension_id FROM #__extensions WHERE type = 'component' AND element = 'com_newsfeeds');
SET @stage         = (SELECT id FROM #__workflow_stages WHERE workflow_id = 1 AND `default` = 1 LIMIT 1);

-- ---------------------------------------------------------------------------------------------
-- Categories (nested set: appended after the last node, the root is widened)
-- ---------------------------------------------------------------------------------------------
SET @c = (SELECT rgt FROM #__categories WHERE id = 1);
UPDATE #__categories SET rgt = @c + 10 WHERE id = 1;

INSERT INTO #__categories
    (id, parent_id, lft, rgt, level, path, extension, title, alias, description, published, access,
     params, metadata, created_time, modified_time, language)
VALUES
    -- public category with the test articles
    (9000, 1, @c,     @c + 1, 1, 'sw-test',            'com_content',   'SW Test',            'sw-test',            '', 1, 1, '{}', '{}', @now, @now, '*'),
    -- category only for registered users: its public article must not be listed
    (9001, 1, @c + 2, @c + 3, 1, 'sw-test-registered', 'com_content',   'SW Test Registered', 'sw-test-registered', '', 1, 2, '{}', '{}', @now, @now, '*'),
    -- unpublished category: its public article must not be listed
    (9002, 1, @c + 4, @c + 5, 1, 'sw-test-unpublished','com_content',   'SW Test Unpublished','sw-test-unpublished','', 0, 1, '{}', '{}', @now, @now, '*'),
    -- more articles than one news sitemap file may contain
    (9003, 1, @c + 8, @c + 9, 1, 'sw-test-large',      'com_content',   'SW Test Large',      'sw-test-large',      '', 1, 1, '{}', '{}', @now, @now, '*'),
    (9010, 1, @c + 6, @c + 7, 1, 'sw-test-feeds',      'com_newsfeeds', 'SW Test Feeds',      'sw-test-feeds',      '', 1, 1, '{}', '{}', @now, @now, '*');

-- ---------------------------------------------------------------------------------------------
-- Articles
-- ---------------------------------------------------------------------------------------------
INSERT INTO #__content
    (id, title, alias, introtext, `fulltext`, state, catid, created, modified, publish_up, publish_down,
     images, urls, attribs, metadesc, metadata, access, language, featured)
VALUES
    -- public, recent (news sitemap), intro image (image sitemap), '&' and a control character in the title
    (9000, CONCAT('SW Public & Recent', CHAR(11)), 'sw-public', '<p>public</p>', '', 1, 9000,
     @now - INTERVAL 1 HOUR, @now, @now - INTERVAL 1 HOUR, NULL,
     '{"image_intro":"images\\/joomla_black.png","image_fulltext":""}', '{}', '{}', '', '{}', 1, '*', 0),
    -- XML: no (registered)
    (9001, 'SW Registered', 'sw-registered', '<p>registered</p>', '', 1, 9000,
     @now - INTERVAL 2 HOUR, @now, @now - INTERVAL 2 HOUR, NULL, '{}', '{}', '{}', '', '{}', 2, '*', 0),
    -- XML: no (unpublished)
    (9002, 'SW Unpublished', 'sw-unpublished', '<p>unpublished</p>', '', 0, 9000,
     @now - INTERVAL 3 HOUR, @now, @now - INTERVAL 3 HOUR, NULL, '{}', '{}', '{}', '', '{}', 1, '*', 0),
    -- XML: no (publish_up in the future)
    (9003, 'SW Future', 'sw-future', '<p>future</p>', '', 1, 9000,
     @now - INTERVAL 4 HOUR, @now, @now + INTERVAL 7 DAY, NULL, '{}', '{}', '{}', '', '{}', 1, '*', 0),
    -- XML: no (publish_down in the past)
    (9004, 'SW Expired', 'sw-expired', '<p>expired</p>', '', 1, 9000,
     @now - INTERVAL 5 HOUR, @now, @now - INTERVAL 30 DAY, @now - INTERVAL 1 DAY, '{}', '{}', '{}', '', '{}', 1, '*', 0),
    -- XML: no (public article in a registered category)
    (9005, 'SW In Registered Category', 'sw-in-registered-category', '<p>x</p>', '', 1, 9001,
     @now - INTERVAL 6 HOUR, @now, @now - INTERVAL 6 HOUR, NULL, '{}', '{}', '{}', '', '{}', 1, '*', 0),
    -- old (not in the news sitemap), image embedded in the text (image sitemap)
    (9006, 'SW Old With Image', 'sw-old-with-image', '<p><img src="images/powered_by.png" alt="x"></p>', '', 1, 9000,
     '2020-01-01 10:00:00', '2020-01-02 10:00:00', '2020-01-01 10:00:00', NULL, '{}', '{}', '{}', '', '{}', 1, '*', 0),
    -- XML: no (public article in an unpublished category)
    (9007, 'SW In Unpublished Category', 'sw-in-unpublished-category', '<p>x</p>', '', 1, 9002,
     @now - INTERVAL 7 HOUR, @now, @now - INTERVAL 7 HOUR, NULL, '{}', '{}', '{}', '', '{}', 1, '*', 0);

INSERT INTO #__workflow_associations (item_id, stage_id, extension)
SELECT id, @stage, 'com_content.article' FROM #__content WHERE id BETWEEN 9000 AND 9099;

-- 1,005 recent articles: the news sitemap is split after 1,000 URLs (#157)
INSERT INTO #__content
    (id, title, alias, introtext, `fulltext`, state, catid, created, modified, publish_up, publish_down,
     images, urls, attribs, metadesc, metadata, access, language, featured)
SELECT 990000 + seq, CONCAT('SW Large ', seq), CONCAT('sw-large-', seq), '<p>x</p>', '', 1, 9003,
       @now - INTERVAL 1 HOUR, @now, @now - INTERVAL 1 HOUR, NULL, '{}', '{}', '{}', '', '{}', 1, '*', 0
FROM seq_0_to_1004;
INSERT INTO #__workflow_associations (item_id, stage_id, extension)
SELECT id, @stage, 'com_content.article' FROM #__content WHERE catid = 9003;

-- ---------------------------------------------------------------------------------------------
-- Newsfeeds
-- ---------------------------------------------------------------------------------------------
INSERT INTO #__newsfeeds
    (id, catid, name, alias, link, published, access, params, created, modified, metadesc, metadata,
     description, images, language)
VALUES
    (9000, 9010, 'SW Feed Public',      'sw-feed-public',      'https://www.example.com/feed-public',      1, 1, '{}', @now, @now, '', '{}', '', '{}', '*'),
    -- XML: no (unpublished)
    (9001, 9010, 'SW Feed Unpublished', 'sw-feed-unpublished', 'https://www.example.com/feed-unpublished', 0, 1, '{}', @now, @now, '', '{}', '', '{}', '*'),
    -- XML: no (registered)
    (9002, 9010, 'SW Feed Registered',  'sw-feed-registered',  'https://www.example.com/feed-registered',  1, 2, '{}', @now, @now, '', '{}', '', '{}', '*');

-- ---------------------------------------------------------------------------------------------
-- Menu 'swtest' (nested set: appended after the last node, the root is widened)
-- ---------------------------------------------------------------------------------------------
INSERT INTO #__menu_types (id, asset_id, menutype, title, description, client_id)
VALUES (9000, 0, 'swtest', 'SW Test Menu', 'SchuWeb Sitemap integration test', 0),
       (9001, 0, 'swtest-other', 'SW Test Other Menu', 'SchuWeb Sitemap integration test, not in a sitemap', 0),
       (9002, 0, 'swtest-large', 'SW Test Large Menu', 'SchuWeb Sitemap integration test, sitemap 9002', 0);

SET @m = (SELECT rgt FROM #__menu WHERE id = 1);
UPDATE #__menu SET rgt = @m + 60 WHERE id = 1;

INSERT INTO #__menu
    (id, menutype, title, alias, path, link, type, published, parent_id, level, component_id,
     browserNav, access, img, params, lft, rgt, home, language, client_id)
VALUES
    -- category blog: lists the public articles 9000 and 9006
    (9000, 'swtest', 'SW Category Blog', 'sw-blog', 'sw-blog',
     'index.php?option=com_content&view=category&layout=blog&id=9000', 'component', 1, 1, 1, @com_content,
     0, 1, '', '{}', @m, @m + 1, 0, '*', 0),
    (9001, 'swtest', 'SW Article Public', 'sw-article-public', 'sw-article-public',
     'index.php?option=com_content&view=article&id=9000', 'component', 1, 1, 1, @com_content,
     0, 1, '', '{}', @m + 2, @m + 3, 0, '*', 0),
    -- XML: no (article is registered)
    (9002, 'swtest', 'SW Article Registered', 'sw-article-registered', 'sw-article-registered',
     'index.php?option=com_content&view=article&id=9001', 'component', 1, 1, 1, @com_content,
     0, 1, '', '{}', @m + 4, @m + 5, 0, '*', 0),
    -- XML: no, and no PHP warning (article doesn't exist)
    (9003, 'swtest', 'SW Article Missing', 'sw-article-missing', 'sw-article-missing',
     'index.php?option=com_content&view=article&id=99999', 'component', 1, 1, 1, @com_content,
     0, 1, '', '{}', @m + 6, @m + 7, 0, '*', 0),
    -- XML: no (article is unpublished)
    (9004, 'swtest', 'SW Article Unpublished', 'sw-article-unpublished', 'sw-article-unpublished',
     'index.php?option=com_content&view=article&id=9002', 'component', 1, 1, 1, @com_content,
     0, 1, '', '{}', @m + 8, @m + 9, 0, '*', 0),
    -- alias of 9001: its URL must not appear twice
    (9005, 'swtest', 'SW Alias', 'sw-alias', 'sw-alias',
     'index.php?Itemid=', 'alias', 1, 1, 1, 0,
     0, 1, '', '{"aliasoptions":"9001","alias_redirect":"0"}', @m + 10, @m + 11, 0, '*', 0),
    -- XML: no (external URL)
    (9006, 'swtest', 'SW External URL', 'sw-external-url', 'sw-external-url',
     'https://www.example.com/external', 'url', 1, 1, 1, 0,
     0, 1, '', '{}', @m + 12, @m + 13, 0, '*', 0),
    -- internal link without Itemid: gets its own Itemid, absolute in the XML, no double escaped '&'
    -- (com_users: no sitemap plugin, so nothing else produces this URL)
    (9007, 'swtest', 'SW Relative URL', 'sw-relative-url', 'sw-relative-url',
     'index.php?option=com_users&view=login&sw=1', 'url', 1, 1, 1, 0,
     0, 1, '', '{}', @m + 14, @m + 15, 0, '*', 0),
    -- absolute URL of the own site: listed as it is
    -- (not a com_content link, "remove duplicate menu items" would drop it next to the blog)
    (9008, 'swtest', 'SW Own Domain URL', 'sw-own-domain-url', 'sw-own-domain-url',
     '@@BASE@@/sw-own-page.html?a=1&b=2', 'url', 1, 1, 1, 0,
     0, 1, '', '{}', @m + 16, @m + 17, 0, '*', 0),
    -- XML: no (feed link)
    (9009, 'swtest', 'SW Feed URL', 'sw-feed-url', 'sw-feed-url',
     'index.php?option=com_content&view=category&id=9000&format=feed&type=rss', 'url', 1, 1, 1, 0,
     0, 1, '', '{}', @m + 18, @m + 19, 0, '*', 0),
    -- heading: not a URL itself, but its child is listed
    (9010, 'swtest', 'SW Heading', 'sw-heading', 'sw-heading',
     '', 'heading', 1, 1, 1, 0,
     0, 1, '', '{}', @m + 20, @m + 23, 0, '*', 0),
    (9011, 'swtest', 'SW Child Article', 'sw-child-article', 'sw-heading/sw-child-article',
     'index.php?option=com_content&view=article&id=9006', 'component', 1, 9010, 2, @com_content,
     0, 1, '', '{}', @m + 21, @m + 22, 0, '*', 0),
    -- XML: no (menu item is registered)
    (9012, 'swtest', 'SW Registered Menu Item', 'sw-registered-menu-item', 'sw-registered-menu-item',
     'index.php?option=com_content&view=category&layout=blog&id=9001', 'component', 1, 1, 1, @com_content,
     0, 2, '', '{}', @m + 24, @m + 25, 0, '*', 0),
    -- XML: no (menu item is unpublished)
    (9013, 'swtest', 'SW Unpublished Menu Item', 'sw-unpublished-menu-item', 'sw-unpublished-menu-item',
     'index.php?option=com_content&view=category&layout=blog&id=9002', 'component', 0, 1, 1, @com_content,
     0, 1, '', '{}', @m + 26, @m + 27, 0, '*', 0),
    -- XML: no (excluded in the sitemap's excluded_items)
    (9014, 'swtest', 'SW Excluded Item', 'sw-excluded-item', 'sw-excluded-item',
     '@@BASE@@/sw-excluded-page.html', 'url', 1, 1, 1, 0,
     0, 1, '', '{}', @m + 28, @m + 29, 0, '*', 0),
    -- newsfeed category: public feed linked to its Joomla page, not to the external feed URL
    (9015, 'swtest', 'SW Newsfeeds', 'sw-newsfeeds', 'sw-newsfeeds',
     'index.php?option=com_newsfeeds&view=category&id=9010', 'component', 1, 1, 1, @com_newsfeeds,
     0, 1, '', '{}', @m + 30, @m + 31, 0, '*', 0),
    -- URL relative to the server root: absolute in the XML
    (9016, 'swtest', 'SW Root Relative URL', 'sw-root-relative-url', 'sw-root-relative-url',
     '/sw-root-relative.html', 'url', 1, 1, 1, 0,
     0, 1, '', '{}', @m + 32, @m + 33, 0, '*', 0),
    -- alias that comes BEFORE the item it points to: the target URL must still appear only once
    (9017, 'swtest', 'SW Alias First', 'sw-alias-first', 'sw-alias-first',
     'index.php?Itemid=', 'alias', 1, 1, 1, 0,
     0, 1, '', '{"aliasoptions":"9018","alias_redirect":"0"}', @m + 34, @m + 35, 0, '*', 0),
    (9018, 'swtest', 'SW Alias Target', 'sw-alias-target', 'sw-alias-target',
     'index.php?option=com_users&view=reset', 'component', 1, 1, 1,
     (SELECT extension_id FROM #__extensions WHERE type = 'component' AND element = 'com_users'),
     0, 1, '', '{}', @m + 36, @m + 37, 0, '*', 0),

    -- menu 'swtest-other' (not in a sitemap), used by dev/test.sh to check the page heading (h1):
    -- sitemap 9000 opened with the Itemid of another page: heading = sitemap title, not 'SW Wrong Heading' (#170)
    (9019, 'swtest-other', 'SW Other Page', 'sw-other-page', 'sw-other-page',
     'index.php?option=com_users&view=remind', 'component', 1, 1, 1,
     (SELECT extension_id FROM #__extensions WHERE type = 'component' AND element = 'com_users'),
     0, 1, '', '{"show_page_heading":"1","page_heading":"SW Wrong Heading"}', @m + 38, @m + 39, 0, '*', 0),
    -- own menu item of sitemap 9001 (9000 has none): heading = its page heading
    (9020, 'swtest-other', 'SW Sitemap Menu Item', 'sw-sitemap-menu-item', 'sw-sitemap-menu-item',
     'index.php?option=com_schuweb_sitemap&view=sitemap&id=9001', 'component', 1, 1, 1,
     (SELECT extension_id FROM #__extensions WHERE type = 'component' AND element = 'com_schuweb_sitemap'),
     0, 1, '', '{"show_page_heading":"1","page_heading":"SW Own Heading"}', @m + 40, @m + 41, 0, '*', 0),

    -- two anchors of the same page: one URL without the anchor in the XML (#142)
    (9021, 'swtest', 'SW Anchor One', 'sw-anchor-one', 'sw-anchor-one',
     '/sw-anchor-page.html#one', 'url', 1, 1, 1, 0,
     0, 1, '', '{}', @m + 42, @m + 43, 0, '*', 0),
    (9022, 'swtest', 'SW Anchor Two', 'sw-anchor-two', 'sw-anchor-two',
     '/sw-anchor-page.html#two', 'url', 1, 1, 1, 0,
     0, 1, '', '{}', @m + 44, @m + 45, 0, '*', 0),
    -- internal link with an anchor: the Itemid goes in front of the anchor, no anchor in the XML (#142)
    (9023, 'swtest', 'SW Internal Anchor', 'sw-internal-anchor', 'sw-internal-anchor',
     'index.php?option=com_users&view=login&sw=2#part', 'url', 1, 1, 1, 0,
     0, 1, '', '{}', @m + 46, @m + 47, 0, '*', 0),
    -- XML: no (anchor on the current page) (#142)
    (9024, 'swtest', 'SW Only Anchor', 'sw-only-anchor', 'sw-only-anchor',
     '#sw-top', 'url', 1, 1, 1, 0,
     0, 1, '', '{}', @m + 48, @m + 49, 0, '*', 0),

    -- hidden in the menu: 9000 (default options) lists it in the XML only, 9001 in the HTML only (#156)
    (9027, 'swtest', 'SW Hidden', 'sw-hidden', 'sw-hidden',
     '/sw-hidden.html', 'url', 1, 1, 1, 0,
     0, 1, '', '{"menu_show":0}', @m + 54, @m + 57, 0, '*', 0),
    -- follows its parent
    (9028, 'swtest', 'SW Child Of Hidden', 'sw-child-of-hidden', 'sw-hidden/sw-child-of-hidden',
     '/sw-child-of-hidden.html', 'url', 1, 9027, 2, 0,
     0, 1, '', '{"menu_show":1}', @m + 55, @m + 56, 0, '*', 0),

    -- the only item of sitemap 9002 (#157)
    (9029, 'swtest-large', 'SW Large', 'sw-large', 'sw-large',
     'index.php?option=com_content&view=category&layout=blog&id=9003', 'component', 1, 1, 1, @com_content,
     0, 1, '', '{}', @m + 58, @m + 59, 0, '*', 0),
    -- XML: no (an anchor behind index.php is the current page, too)
    (9025, 'swtest', 'SW Index Anchor', 'sw-index-anchor', 'sw-index-anchor',
     'index.php?#sw-top', 'url', 1, 1, 1, 0,
     0, 1, '', '{}', @m + 50, @m + 51, 0, '*', 0),
    -- XML: no (alias without a menu item)
    (9026, 'swtest', 'SW Alias Without Target', 'sw-alias-without-target', 'sw-alias-without-target',
     'index.php?Itemid=', 'alias', 1, 1, 1, 0,
     0, 1, '', '{"aliasoptions":""}', @m + 52, @m + 53, 0, '*', 0);

-- ---------------------------------------------------------------------------------------------
-- Sitemaps with the same menu
--   9000 'swtest':       default options (no duplicate removal) -> swtest.xml, swtest_images.xml, swtest_news.xml
--   9001 'swtest-dedup': "remove duplicates" and "remove duplicate menu items" on -> swtest-dedup.xml,
--                        hidden menu items in the HTML sitemap, not in the XML
--   9002 'swtest-large': 1,005 articles -> swtest-large.xml, swtest-large_news.xml (index) and its two parts
-- ---------------------------------------------------------------------------------------------
INSERT INTO #__schuweb_sitemap
    (id, title, alias, introtext, attribs, selections, excluded_items, is_default, state, access, created)
VALUES
    (9000, 'SW Test Sitemap', 'swtest', '',
     '{"showintro":"1","show_menutitle":"1","classname":"","columns":"","remove_duplicate":"0","remove_duplicate_menu":"0","include_link":"1","compress_xml":"0","xmlLastMod":"1","xmlInsertChangeFreq":"1","xmlInsertPriority":"1","news_publication_name":"SW Test"}',
     '{"swtest":{"enabled":"1","order":"1","priority":"0.5","changefreq":"weekly"}}',
     '{"9014":["itemid9014"]}', 0, 1, 1, @now),
    (9001, 'SW Test Sitemap Dedup', 'swtest-dedup', '',
     '{"showintro":"1","show_menutitle":"1","classname":"","columns":"","remove_duplicate":"1","remove_duplicate_menu":"1","html_hidden_items":"1","xml_hidden_items":"0","include_link":"1","compress_xml":"0","xmlLastMod":"1","xmlInsertChangeFreq":"1","xmlInsertPriority":"1","news_publication_name":"SW Test"}',
     '{"swtest":{"enabled":"1","order":"1","priority":"0.5","changefreq":"weekly"}}',
     '{"9014":["itemid9014"]}', 0, 1, 1, @now),
    (9002, 'SW Test Sitemap Large', 'swtest-large', '',
     '{"showintro":"1","show_menutitle":"1","classname":"","columns":"","remove_duplicate":"0","remove_duplicate_menu":"0","include_link":"1","compress_xml":"1","xmlLastMod":"1","xmlInsertChangeFreq":"1","xmlInsertPriority":"1","news_publication_name":"SW Test"}',
     '{"swtest-large":{"enabled":"1","order":"1","priority":"0.5","changefreq":"weekly"}}',
     '', 0, 1, 1, @now);

-- ---------------------------------------------------------------------------------------------
-- Scheduler tasks writing the files of the sitemaps (run by dev/test.sh via webcron)
-- ---------------------------------------------------------------------------------------------
INSERT INTO #__scheduler_tasks
    (id, asset_id, title, type, execution_rules, cron_rules, state, params, priority, ordering,
     cli_exclusive, created, created_by, next_execution)
VALUES
    (9000, 0, 'SW Test Sitemap', 'schuweb.sitemap.update',
     '{"rule-type":"manual"}', '{"type":"manual","exp":""}', 1,
     '{"sitemap":9000,"type":["sitemap","images","news"]}', 0, 0, 0, @now, 0, NULL),
    (9001, 0, 'SW Test Sitemap Dedup', 'schuweb.sitemap.update',
     '{"rule-type":"manual"}', '{"type":"manual","exp":""}', 1,
     '{"sitemap":9001,"type":["sitemap"]}', 0, 0, 0, @now, 0, NULL),
    (9002, 0, 'SW Test Sitemap Large', 'schuweb.sitemap.update',
     '{"rule-type":"manual"}', '{"type":"manual","exp":""}', 1,
     '{"sitemap":9002,"type":["sitemap","news"]}', 0, 0, 0, @now, 0, NULL);

-- ---------------------------------------------------------------------------------------------
-- Temporary super user for the backend round of dev/test.sh (password is random per run)
-- ---------------------------------------------------------------------------------------------
INSERT INTO #__users
    (id, name, username, email, password, block, sendEmail, registerDate, params, activation, requireReset)
VALUES
    (9000, 'SW Test Admin', 'swtest-admin', 'swtest-admin@example.invalid', '@@ADMIN_HASH@@', 0, 0, @now, '{}', '', 0);
INSERT INTO #__user_usergroup_map (user_id, group_id) VALUES (9000, 8);
