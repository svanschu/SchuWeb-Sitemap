<?php
/**
 * @version     sw.build.version
 * @copyright   Copyright (C) 2024 - 2025 Sven Schultschik. All rights reserved
 * @license     GPL-3.0-or-later
 * @author      Sven Schultschik (extensions@schultschik.de)
 * @link        extensions.schultschik.de
 */

namespace SchuWeb\Component\Sitemap\Site\Model;

use Exception;
use Joomla\CMS\Application\CMSApplicationInterface;
use Joomla\CMS\Component\ComponentHelper;
use Joomla\CMS\Factory;
use Joomla\CMS\Date\Date;
use Joomla\CMS\MVC\Model\BaseDatabaseModel;
use Joomla\CMS\MVC\Factory\MVCFactoryInterface;
use Joomla\CMS\Language\Text;
use Joomla\CMS\Uri\Uri;
use Joomla\Registry\Registry;
use SchuWeb\Component\Sitemap\Site\Helper\RouteHelper;

defined('_JEXEC') or die;

/**
 * SchuWeb_Sitemap Component Sitemap Model
 *
 * @package        SchuWeb_Sitemap
 * @subpackage     com_schuweb_sitemap
 * @since          5.1.0
 */
class SitemapXmlModel extends BaseDatabaseModel
{
    /**
     * URLs allowed in one sitemap file (sitemaps.org)
     *
     * @since __BUMP_VERSION__
     */
    private const MAX_URLS = 50000;

    /**
     * URLs allowed in one news sitemap file (Google)
     *
     * @since __BUMP_VERSION__
     */
    private const MAX_URLS_NEWS = 1000;

    /**
     * Size in bytes at which the next file is started. 50 MB are allowed, the rest is left for the last URL.
     *
     * @since __BUMP_VERSION__
     */
    private const MAX_SIZE = 45 * 1024 * 1024;

    /**
     * XML sitemap object
     * 
     * @var \XMLWriter
     * @since 5.1.0
     */
    private \XMLWriter $xw;

    /**
     *
     * @var array  Stores the list of links that have been already included in
     *             the sitemap to avoid duplicated items
     * @since 5.1.0
     */
    private array $_links = [];

    /**
     * @var int id of the sitemap to be created
     * 
     * @since 5.1.0
     */
    private int $_pk;

    /**
     * Which types of sitemap should be generated
     * 
     * @var array
     * @since 5.1.0
     */
    private array $_types;

    /**
     * @var string Name of the XML file without extension
     *
     * @since __BUMP_VERSION__
     */
    private string $fileName = '';

    /**
     * @var string XML of the current file, as far as it is finished
     *
     * @since __BUMP_VERSION__
     */
    private string $xml = '';

    /**
     * @var int Number of URLs in the current file
     *
     * @since __BUMP_VERSION__
     */
    private int $urlCount = 0;

    /**
     * @var string[] Names of the files already written, if the sitemap is too large for one file
     *
     * @since __BUMP_VERSION__
     */
    private array $parts = [];

    /**
     * @var bool A file could not be written
     *
     * @since __BUMP_VERSION__
     */
    private bool $writeFailed = false;

    /**
     * Constructor
     *
     * @param   array                 $config   An array of configuration options (name, state, dbo, table_path, ignore_request).
     * @param   ?MVCFactoryInterface  $factory  The factory.
     *
     * @since   5.1.0
     * @throws  \Exception
     */
    public function __construct($config = [], ?MVCFactoryInterface $factory = null)
    {
        parent::__construct($config, $factory);

        if (!is_null($config['pk']) && !empty($config['pk']) && is_int($config['pk']))
            $this->_pk = $config['pk'];
        else
            throw new \RuntimeException('Invalid value for pk');
    }

    /**
     * Create news sitemap xml file
     * 
     * @return void
     * @since 5.1.0
     */
    public function createxmlnews()
    {
        $site_sitemap_model = $this->getMVCFactory()->createModel('Sitemap', 'Site', ['ignore_request' => true]);
        $site_sitemap_model->setNewssitemap(true);
        $this->createSitemapXml($site_sitemap_model);
    }

    /**
     * Create images sitemap xml file
     * 
     * @return void
     * @since 5.1.0
     */
    public function createxmlimages()
    {
        $site_sitemap_model = $this->getMVCFactory()->createModel('Sitemap', 'Site', ['ignore_request' => true]);
        $site_sitemap_model->setImagesitemap(true);
        $this->createSitemapXml($site_sitemap_model);
    }

    /**
     * Create sitemap xml file
     * 
     * @return void
     * @since 5.1.0
     */
    public function createxml()
    {
        $site_sitemap_model = $this->getMVCFactory()->createModel('Sitemap', 'Site', ['ignore_request' => true]);
        $this->createSitemapXml($site_sitemap_model);
    }

    /**
     * Create actually the xml file for sitemap, news and images
     * 
     * @return void
     * @since 5.1.0
     */
    private function createSitemapXml(&$site_sitemap_model)
    {
        // Every XML file has its own list of already included links
        $this->_links = [];

        $site_sitemap_model->setState('sitemap.id', $this->_pk);

        $params = ComponentHelper::getParams('com_schuweb_sitemap');
        $site_sitemap_model->setState('params', $params);

        //TODO make it variable throught site settings
        $site_sitemap_model->setLanguageFilter(false);

        $site_sitemap_model->setXmlsitemap(true);

        $nodes = $site_sitemap_model->getNodes();

        $params = $site_sitemap_model->getState('params');

        $sitemapname = $site_sitemap_model->getName();
        if ($site_sitemap_model->isDefault())
            $sitemapname = 'sitemap';
        if ($site_sitemap_model->isNewssitemap())
            $sitemapname .= '_news';
        if ($site_sitemap_model->isImagesitemap())
            $sitemapname .= '_images';

        $this->fileName    = $sitemapname;
        $this->parts       = [];
        $this->writeFailed = false;

        $oldParts = $this->getWrittenParts();

        $this->startUrlset($site_sitemap_model);

        foreach ($nodes as $node) {
            $this->printNode(
                $node,
                $site_sitemap_model
            );
        }

        if ($this->parts === []) {
            $this->writeFile($this->fileName . '.xml', $this->endUrlset($params));
        } else {
            // Too large for one file: the file with the known name becomes the index of the others
            $this->writePart($params);

            if (!$this->writeFailed) {
                $this->writeFile($this->fileName . '.xml', $this->getIndex());
            }
        }

        if ($this->writeFailed) {
            return;
        }

        // The sitemap got smaller
        foreach (array_diff($oldParts, $this->parts) as $file) {
            if (is_file(JPATH_SITE . '/' . $file)) {
                unlink(JPATH_SITE . '/' . $file);
            }
        }
    }

    /**
     * Start the XML of a new file
     *
     * @param   SitemapModel  $site_sitemap_model  The sitemap
     *
     * @return  void
     *
     * @since   __BUMP_VERSION__
     */
    private function startUrlset(SitemapModel $site_sitemap_model): void
    {
        $this->xml      = '';
        $this->urlCount = 0;

        $this->xw = xmlwriter_open_memory();
        xmlwriter_set_indent($this->xw, 1);
        $res = xmlwriter_set_indent_string($this->xw, ' ');

        xmlwriter_start_document($this->xw, '1.0', 'UTF-8');

        xmlwriter_start_element($this->xw, 'urlset');

        xmlwriter_start_attribute($this->xw, 'xmlns:xsi');
        xmlwriter_text($this->xw, "http://www.w3.org/2001/XMLSchema-instance");
        xmlwriter_end_attribute($this->xw);

        xmlwriter_start_attribute($this->xw, 'xsi:schemaLocation');
        xmlwriter_text($this->xw, "http://www.sitemaps.org/schemas/sitemap/0.9 http://www.sitemaps.org/schemas/sitemap/0.9/sitemap.xsd");
        xmlwriter_end_attribute($this->xw);

        xmlwriter_start_attribute($this->xw, 'xmlns');
        xmlwriter_text($this->xw, "http://www.sitemaps.org/schemas/sitemap/0.9");
        xmlwriter_end_attribute($this->xw);

        if ($site_sitemap_model->isImagesitemap()) {
            xmlwriter_start_attribute($this->xw, 'xmlns:image');
            xmlwriter_text($this->xw, "http://www.google.com/schemas/sitemap-image/1.1");
            xmlwriter_end_attribute($this->xw);
        }

        if ($site_sitemap_model->isNewssitemap()) {
            xmlwriter_start_attribute($this->xw, 'xmlns:news');
            xmlwriter_text($this->xw, "http://www.google.com/schemas/sitemap-news/0.9");
            xmlwriter_end_attribute($this->xw);
        }
    }

    /**
     * Finish the XML of the current file
     *
     * @param   Registry  $params  The parameters of the sitemap
     *
     * @return  string
     *
     * @since   __BUMP_VERSION__
     */
    private function endUrlset(Registry $params): string
    {
        xmlwriter_end_element($this->xw);

        xmlwriter_end_document($this->xw);

        $xml       = $this->xml . xmlwriter_output_memory($this->xw);
        $this->xml = '';

        if ($params->get('compress_xml')) {
            $dom = new \DOMDocument("1.0");

            // Preserve redundant spaces (`true` by default)
            $dom->preserveWhiteSpace = false;

            // Disable automatic document indentation
            $dom->formatOutput = false;

            $dom->loadXML($xml);

            /** @var string $minifiedXml  */
            $xml = $dom->saveXML();
        }

        return $xml;
    }

    /**
     * Finish the current file and write it as the next part of the sitemap, e.g. sitemap_1.xml.
     * An alias doesn't contain underscores, so this is not the file of another sitemap.
     *
     * @param   Registry  $params  The parameters of the sitemap
     *
     * @return  void
     *
     * @since   __BUMP_VERSION__
     */
    private function writePart(Registry $params): void
    {
        $file          = $this->fileName . '_' . (\count($this->parts) + 1) . '.xml';
        $this->parts[] = $file;

        $this->writeFile($file, $this->endUrlset($params));
    }

    /**
     * The sitemap index with the written files
     *
     * @return  string
     *
     * @since   __BUMP_VERSION__
     */
    private function getIndex(): string
    {
        $xw = new \XMLWriter();
        $xw->openMemory();
        $xw->setIndent(true);
        $xw->setIndentString(' ');
        $xw->startDocument('1.0', 'UTF-8');
        $xw->startElement('sitemapindex');
        $xw->writeAttribute('xmlns', 'http://www.sitemaps.org/schemas/sitemap/0.9');

        foreach ($this->parts as $file) {
            $xw->startElement('sitemap');
            $xw->writeElement('loc', Uri::root() . rawurlencode($file));
            $xw->writeElement('lastmod', gmdate('Y-m-d\TH:i:s\Z'));
            $xw->endElement();
        }

        $xw->endElement();
        $xw->endDocument();

        return $xw->outputMemory();
    }

    /**
     * The files listed in the sitemap index that was written last time
     *
     * @return  string[]  Empty if the sitemap was a single file
     *
     * @since   __BUMP_VERSION__
     */
    private function getWrittenParts(): array
    {
        $path = JPATH_SITE . '/' . $this->fileName . '.xml';

        if (!is_file($path) || !str_contains((string) file_get_contents($path, false, null, 0, 500), '<sitemapindex')) {
            return [];
        }

        $pattern = '#/(' . preg_quote(rawurlencode($this->fileName), '#') . '_\d+\.xml)</loc>#';
        preg_match_all($pattern, (string) file_get_contents($path), $matches);

        return array_map('rawurldecode', $matches[1]);
    }

    /**
     * Write a file into the root folder of the site
     *
     * @param   string  $file  The file name
     * @param   string  $xml   The content
     *
     * @return  void
     *
     * @since   __BUMP_VERSION__
     */
    private function writeFile(string $file, string $xml): void
    {
        $path    = JPATH_SITE . '/' . $file;
        $xmlfile = fopen($path, "w");
        if (!$xmlfile) {
            $this->writeFailed = true;
            Factory::getApplication()->enqueueMessage(
                Text::sprintf('SCHUWEB_SITEMAP_XML_ERROR_OPEN_FILE', $path), CMSApplicationInterface::MSG_CRITICAL);
            return;
        }
        fwrite($xmlfile, $xml);
        fclose($xmlfile);
    }

    /**
     * Print Node of XML file
     * 
     * @return void
     * @since 5.1.0
     */
    private function printNode(&$node, &$site_sitemap_model)
    {
        if ($this->writeFailed) {
            return;
        }

        $params = $site_sitemap_model->getState('params');

        $newssitemap           = $site_sitemap_model->isNewssitemap();
        $news_publication_name = $site_sitemap_model->getNewsPublicationName();

        if ($node->browserNav != 3 && !isset($node->htmllink)) {
            $node->htmllink = RouteHelper::link($node->link, false, (int) ($node->secure ?? 0), true);
        }

        // Search engines ignore the anchor: /page#a and /page#b are the same page
        if (isset($node->htmllink)) {
            $node->htmllink = explode('#', $node->htmllink, 2)[0];
        }

        $diff = -1;
        if ($newssitemap && isset($node->modified)) {
            $oldest   = date_add(date_create(), date_interval_create_from_date_string('-2 days'));
            $interval = date_diff($oldest, date_create($node->modified));
            $diff     = intval($interval->format('%R%a')) + 1;
        }

        // ignore "no link" && ignore links that have been added already
        if (
            $node->browserNav != 3 && empty($this->_links[$node->htmllink])
            // Ignore nodes without modified date on news sitemap
            && !($newssitemap && (!isset($node->modified) || $diff < 0))
            // Ignore nodes without images on image sitemap
            && !($site_sitemap_model->isImagesitemap() && empty($node->images))
        ) {

            // Aliases are recorded as well: they have the same URL as the menu item they point to,
            // which must not be written a second time. Child nodes are printed independently.
            $this->_links[$node->htmllink] = 1;

            if (
                $this->urlCount >= ($newssitemap ? self::MAX_URLS_NEWS : self::MAX_URLS)
                || \strlen($this->xml) >= self::MAX_SIZE
            ) {
                $this->writePart($params);
                $this->startUrlset($site_sitemap_model);
            }

            if (!isset($node->priority))
                $node->priority = "0.5";

            if (!isset($node->changefreq))
                $node->changefreq = 'daily';

            xmlwriter_start_element($this->xw, 'url');
            xmlwriter_start_element($this->xw, 'loc');
            xmlwriter_write_raw($this->xw, 
            htmlspecialchars($node->htmllink, ENT_QUOTES | ENT_XML1, 'UTF-8')
            );
            xmlwriter_end_element($this->xw);

            if ($newssitemap) {
                xmlwriter_start_element($this->xw, 'news:news');
                xmlwriter_start_element($this->xw, 'news:publication');
                xmlwriter_start_element($this->xw, 'news:name');
                xmlwriter_text($this->xw, $this->xmlText($news_publication_name));
                xmlwriter_end_element($this->xw);
                xmlwriter_start_element($this->xw, 'news:language');
                //ToDo support multi lang
                $app         = Factory::getApplication();
                $languageObj = $app->getLanguage();
                xmlwriter_text($this->xw, $languageObj->get('tag'));
                xmlwriter_end_element($this->xw);
                xmlwriter_end_element($this->xw);
                xmlwriter_start_element($this->xw, 'news:publication_date');
                xmlwriter_text($this->xw, (new Date($node->modified))->toISO8601(true));
                xmlwriter_end_element($this->xw);
                xmlwriter_start_element($this->xw, 'news:title');
                xmlwriter_text($this->xw, $this->xmlText($node->name));
                xmlwriter_end_element($this->xw);
                xmlwriter_end_element($this->xw);
            }

            if ($site_sitemap_model->isImagesitemap()) {
                foreach ($node->images as $image) {
                    xmlwriter_start_element($this->xw, 'image:image');
                    xmlwriter_start_element($this->xw, 'image:loc');
                    xmlwriter_text($this->xw, $this->xmlText($image->src));
                    xmlwriter_end_element($this->xw);
                    xmlwriter_end_element($this->xw);
                }
            }

            if ($params->get('xmlLastMod') != 0) {
                $modified = (isset($node->modified)
                    && $node->modified != FALSE
                    && $node->modified != -1)
                    ? $node->modified : NULL;

                if (!$modified && $newssitemap) {
                    $modified = time();
                }
                if ($modified && !is_numeric($modified)) {
                    $date     = new Date($modified);
                    $modified = $date->toUnix();
                }
                if ($modified) {
                    $modified = gmdate('Y-m-d\TH:i:s\Z', $modified);
                }

                if ($modified && !$newssitemap && !$site_sitemap_model->isImagesitemap()) {
                    xmlwriter_start_element($this->xw, 'lastmod');
                    xmlwriter_text($this->xw, $modified);
                    xmlwriter_end_element($this->xw);
                }
            }

            if (
                $params->get('xmlInsertChangeFreq')
                && $node->changefreq
                && !$newssitemap
                && !$site_sitemap_model->isImagesitemap()
            ) {
                xmlwriter_start_element($this->xw, 'changefreq');
                xmlwriter_text($this->xw, $node->changefreq);
                xmlwriter_end_element($this->xw);
            }

            if (
                $params->get('xmlInsertPriority')
                && $node->priority
                && !$newssitemap
                && !$site_sitemap_model->isImagesitemap()
            ) {
                xmlwriter_start_element($this->xw, 'priority');
                xmlwriter_text($this->xw, $node->priority);
                xmlwriter_end_element($this->xw);
            }

            xmlwriter_end_element($this->xw);

            $this->xml .= xmlwriter_flush($this->xw);
            $this->urlCount++;
        }

        if (isset($node->subnodes)) {
            foreach ($node->subnodes as $subnode) {
                $this->printNode($subnode, $site_sitemap_model);
            }
        }
    }

    /**
     * Remove characters that are not allowed in XML 1.0, e.g. the vertical tab Word inserts for a
     * soft line break. XMLWriter escapes & and <, but writes these characters as they are, which
     * makes the whole file invalid.
     *
     * @param   ?string  $text  Text of an XML element
     *
     * @return  string
     *
     * @since   5.3.3
     */
    private function xmlText(?string $text): string
    {
        $text = mb_scrub((string) $text, 'UTF-8');

        return preg_replace('/[^\x{9}\x{A}\x{D}\x{20}-\x{D7FF}\x{E000}-\x{FFFD}\x{10000}-\x{10FFFF}]/u', '', $text) ?? '';
    }
}
