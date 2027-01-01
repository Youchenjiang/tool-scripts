/**
 * Markdown Toolkit - Unified Module Exports
 */

const txtToMd = require('./txt-to-md');
const htmlToMd = require('./html-to-md');
const extractCode = require('./extract-code');
const tocGenerator = require('./toc-generator');

module.exports = {
  // TXT -> MD
  txtToMd: txtToMd.txtToMd,
  convertTxtToMarkdown: txtToMd.convertTxtToMarkdown,
  splitLongParagraphs: txtToMd.splitLongParagraphs,
  parseSections: txtToMd.parseSections,

  // HTML -> MD
  htmlToMd: htmlToMd.htmlToMd,
  cleanHtmlToMarkdown: htmlToMd.cleanHtmlToMarkdown,
  decodeHtmlEntities: htmlToMd.decodeHtmlEntities,

  // Code extraction
  extractCodeBlocks: extractCode.extractCodeBlocks,
  parseCodeBlocks: extractCode.parseCodeBlocks,

  // TOC
  extractHeadings: tocGenerator.extractHeadings,
  buildToc: tocGenerator.buildToc,
  insertOrUpdateToc: tocGenerator.insertOrUpdateToc,
  slugify: tocGenerator.slugify,
};
