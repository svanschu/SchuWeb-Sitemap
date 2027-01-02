-- Removes the test data of fixture.sql (ids 9000-9099) and shrinks the widened nested set roots.
-- dev/test.sh replaces #__ with the table prefix.

DELETE FROM #__session WHERE userid BETWEEN 9000 AND 9099;
DELETE FROM #__action_logs WHERE user_id BETWEEN 9000 AND 9099;
DELETE FROM #__user_usergroup_map WHERE user_id BETWEEN 9000 AND 9099;
DELETE FROM #__users WHERE id BETWEEN 9000 AND 9099;
DELETE FROM #__scheduler_tasks WHERE id BETWEEN 9000 AND 9099;
DELETE FROM #__schuweb_sitemap WHERE id BETWEEN 9000 AND 9099;
DELETE FROM #__menu WHERE id BETWEEN 9000 AND 9099;
DELETE FROM #__menu_types WHERE id BETWEEN 9000 AND 9099;
DELETE FROM #__newsfeeds WHERE id BETWEEN 9000 AND 9099;
DELETE FROM #__workflow_associations WHERE extension = 'com_content.article' AND item_id BETWEEN 9000 AND 9099;
DELETE FROM #__content WHERE id BETWEEN 9000 AND 9099;
-- the articles of the large news sitemap
DELETE FROM #__workflow_associations WHERE extension = 'com_content.article' AND item_id BETWEEN 990000 AND 991999;
DELETE FROM #__content WHERE catid = 9003 AND id BETWEEN 990000 AND 991999;
DELETE FROM #__categories WHERE id BETWEEN 9000 AND 9099;

SET @m = (SELECT MAX(rgt) FROM #__menu WHERE id <> 1);
UPDATE #__menu SET rgt = GREATEST(@m + 1, lft + 1) WHERE id = 1;
SET @c = (SELECT MAX(rgt) FROM #__categories WHERE id <> 1);
UPDATE #__categories SET rgt = GREATEST(@c + 1, lft + 1) WHERE id = 1;
