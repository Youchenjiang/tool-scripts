const test = require('node:test');
const assert = require('node:assert/strict');
const { buildPaperBuffer, preprocessMarkdown, resolveImageSpec } = require('../src/builder');

test('preprocessMarkdown strips comments and handles reply mode', () => {
  const sample = '# Title\n<!-- note -->\nKeep<!--SUPP-->Hidden<!--/SUPP-->';
  assert.deepEqual(preprocessMarkdown(sample, 'full'), ['# Title', '', 'KeepHidden']);
  assert.deepEqual(preprocessMarkdown(sample, 'reply'), ['# Title', '', 'Keep']);
});

test('resolveImageSpec supports custom [[IMG]] and standard Markdown images', () => {
  const s1 = resolveImageSpec('[[IMG:fig2|Architecture]]', '/tmp');
  assert.equal(s1.key, 'fig2');
  assert.equal(s1.caption, 'Architecture');

  const s2 = resolveImageSpec('![Overview](figs/overview.png)', '/tmp');
  assert.equal(s2.key, 'overview');
  assert.equal(s2.caption, 'Overview');
});

test('buildPaperBuffer produces valid docx zip buffer', async () => {
  const md = [
    '# Sample Paper Title',
    '',
    '## 1. Introduction',
    'First paragraph with **bold** and `code`.',
    '',
    '| Col A | Col B |',
    '| --- | --- |',
    '| 1 | 2 |'
  ].join('\n');

  const buf = await buildPaperBuffer(md, { abstract: 'Test abstract.' });
  assert.ok(Buffer.isBuffer(buf));
  assert.equal(buf.slice(0, 2).toString('utf8'), 'PK');
  assert.ok(buf.length > 2000);
});
