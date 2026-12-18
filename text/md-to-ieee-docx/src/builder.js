const fs = require('fs');
const path = require('path');
const D = require('docx');
const {
  Document, Packer, Paragraph, TextRun, Table, TableRow, TableCell,
  WidthType, ImageRun, AlignmentType, BorderStyle, PageNumber,
  Footer, SectionType, XmlComponent
} = D;

const PAGE_W = 12240; // Letter 8.5 in
const PAGE_H = 15840; // Letter 11 in
const MAR_TB = 1080;  // 0.75 in
const MAR_LR = 936;   // 0.65 in
const COL_SPACE = 360;
const FULL_W = PAGE_W - MAR_LR * 2; // 10368 dxa
const BODY_SZ = 19;   // 9.5 pt
const LINE_SP = 250;

function makeFont(zhFont = 'DFKai-SB') {
  return {
    ascii: 'Times New Roman',
    hAnsi: 'Times New Roman',
    eastAsia: zhFont,
    cs: 'Times New Roman'
  };
}

function preprocessMarkdown(raw, mode = 'full') {
  let src = mode === 'reply'
    ? raw.replace(/<!--SUPP-->[\s\S]*?<!--\/SUPP-->/g, '')
    : raw.replace(/<!--\/?SUPP-->/g, '');
  src = src.replace(/[ \t]*<!--[\s\S]*?-->/g, '');
  return src.split(/\r?\n/).map(x => x.replace(/\r$/, ''));
}

function createRuns(text, font, opt = {}) {
  const out = [];
  const re = /(\*\*([^*]+?)\*\*|`([^`]+?)`|\*([^*\s][^*]*?)\*)/g;
  let last = 0;
  let m;
  while ((m = re.exec(text))) {
    if (m.index > last) {
      out.push(new TextRun({ text: text.slice(last, m.index), font, ...opt }));
    }
    if (m[2]) {
      out.push(new TextRun({ text: m[2], bold: true, font, ...opt }));
    } else if (m[3]) {
      out.push(new TextRun({ text: m[3], font, ...opt }));
    } else {
      out.push(new TextRun({ text: m[4], italics: true, font, ...opt }));
    }
    last = re.lastIndex;
  }
  if (last < text.length) {
    out.push(new TextRun({ text: text.slice(last), font, ...opt }));
  }
  return out;
}

function makeThreeLineTable(lines, targetW, font) {
  const rows = lines
    .filter((_, i) => i !== 1)
    .map(l => l.trim().replace(/^\||\|$/g, '').split('|').map(c => c.trim()));
  const n = rows[0].length;
  const len = Array(n).fill(0);
  rows.forEach(r => r.forEach((c, i) => {
    len[i] = Math.max(len[i], Math.min(c.length, 60));
  }));

  const isGantt = n >= 13;
  let widths;
  if (isGantt) {
    const colW = 320;
    const first = targetW - 12 * colW;
    widths = [first, ...Array(n - 1).fill(colW)];
  } else {
    const minW = n >= 7 ? 720 : 860;
    const tot = len.reduce((a, b) => a + Math.max(b, 4), 0);
    widths = len.map(x => Math.max(minW, Math.floor(targetW * Math.max(x, 4) / tot)));
    let over = widths.reduce((a, b) => a + b, 0) - targetW;
    while (over > 0) {
      const k = widths.indexOf(Math.max(...widths));
      const d = Math.min(over, widths[k] - minW);
      widths[k] -= d;
      over -= d;
      if (d === 0) break;
    }
    widths[n - 1] += targetW - widths.reduce((a, b) => a + b, 0);
  }

  const fs_ = n >= 7 ? 15 : 17;
  const noneBorder = { style: BorderStyle.NONE, size: 0, color: 'auto' };
  const thickBlack = { style: BorderStyle.SINGLE, size: 12, color: '000000' };
  const thinBlack = { style: BorderStyle.SINGLE, size: 6, color: '000000' };

  return new Table({
    width: { size: targetW, type: WidthType.DXA },
    columnWidths: widths,
    rows: rows.map((r, ri) => new TableRow({
      tableHeader: ri === 0,
      cantSplit: true,
      children: r.map((c, ci) => new TableCell({
        width: { size: widths[ci], type: WidthType.DXA },
        borders: {
          top: ri === 0 ? thickBlack : noneBorder,
          bottom: ri === 0 ? thinBlack : (ri === rows.length - 1 ? thickBlack : noneBorder),
          left: noneBorder,
          right: noneBorder
        },
        margins: { top: 35, bottom: 35, left: 60, right: 60 },
        children: [new Paragraph({
          alignment: (isGantt && ci > 0) ? AlignmentType.CENTER : AlignmentType.LEFT,
          spacing: { before: 0, after: 0, line: 220 },
          children: createRuns(c, font, { size: fs_, bold: ri === 0 ? true : undefined })
        })]
      }))
    }))
  });
}

function resolveImageSpec(line, baseDir) {
  let m = line.match(/^\[\[IMG:(\w+)\|(.+)\]\]$/);
  if (m) {
    return { file: path.join(baseDir, `${m[1]}.png`), caption: m[2], key: m[1] };
  }
  m = line.match(/^!\[([^\]]*)\]\(([^)]+)\)$/);
  if (m) {
    const imgPath = path.isAbsolute(m[2]) ? m[2] : path.join(baseDir, m[2]);
    return { file: imgPath, caption: m[1], key: path.basename(m[2], path.extname(m[2])) };
  }
  return null;
}

/**
 * Build a Word Document buffer from Markdown content.
 */
async function buildPaperBuffer(markdownText, options = {}) {
  const {
    baseDir = process.cwd(),
    mode = 'full',
    zhFont = 'DFKai-SB',
    subtitle = '',
    abstract = ''
  } = options;

  const font = makeFont(zhFont);
  const md = preprocessMarkdown(markdownText, mode);
  const sections = [];
  let curChildren = [];
  let curMode = '1col';

  function flushSection(nextMode) {
    if (curChildren.length > 0) {
      sections.push({ mode: curMode, children: curChildren });
      curChildren = [];
    }
    curMode = nextMode;
  }

  function ensureMode(m) {
    if (curMode !== m) flushSection(m);
  }

  let titleDone = false;
  let abstractInjected = false;

  function maybeInjectAbstract() {
    if (abstract && !abstractInjected) {
      abstractInjected = true;
      ensureMode('2col');
      curChildren.push(new Paragraph({
        alignment: AlignmentType.JUSTIFIED,
        spacing: { before: 0, after: 100, line: LINE_SP },
        children: [
          new TextRun({ text: '摘要—', bold: true, italics: true, font, size: BODY_SZ }),
          new TextRun({ text: abstract, bold: true, font, size: BODY_SZ })
        ]
      }));
    }
  }

  for (let i = 0; i < md.length; i++) {
    const l = md[i];
    if (!l.trim() || /^---+$/.test(l.trim())) continue;

    let m;
    if (!titleDone && (m = l.match(/^# (.+)$/))) {
      ensureMode('1col');
      curChildren.push(new Paragraph({
        alignment: AlignmentType.CENTER,
        spacing: { before: 0, after: subtitle ? 80 : 160 },
        children: createRuns(m[1], font, { bold: true, size: 34 })
      }));
      if (subtitle) {
        curChildren.push(new Paragraph({
          alignment: AlignmentType.CENTER,
          spacing: { before: 0, after: 180 },
          children: createRuns(subtitle, font, { italics: true, size: 20, color: '333333' })
        }));
      }
      titleDone = true;
      flushSection('2col');
      maybeInjectAbstract();
      continue;
    }

    maybeInjectAbstract();

    const imgSpec = resolveImageSpec(l.trim(), baseDir);
    if (imgSpec) {
      if (fs.existsSync(imgSpec.file)) {
        const buf = fs.readFileSync(imgSpec.file);
        const w = buf.readUInt32BE(16);
        const h = buf.readUInt32BE(20);
        const isWide = imgSpec.key === 'fig2' || (w > 0 && h > 0 && w / h > 1.35);
        const tw = isWide ? 640 : 310;
        const th = Math.round(tw * h / w);
        const imgRun = new ImageRun({
          type: 'png',
          data: buf,
          transformation: { width: tw, height: th },
          altText: { title: imgSpec.caption, description: imgSpec.caption, name: imgSpec.key }
        });

        ensureMode(isWide ? '1col' : '2col');
        curChildren.push(new Paragraph({
          alignment: AlignmentType.CENTER,
          spacing: { before: 80, after: 40 },
          children: [imgRun]
        }));
        if (imgSpec.caption) {
          curChildren.push(new Paragraph({
            alignment: AlignmentType.CENTER,
            spacing: { before: 0, after: 100 },
            children: createRuns(imgSpec.caption, font, { size: 17, bold: true })
          }));
        }
        if (isWide) flushSection('2col');
      }
      continue;
    }

    if ((m = l.match(/^(#{1,4}) (.+)$/))) {
      ensureMode('2col');
      const level = m[1].length;
      const sz = level <= 2 ? 23 : (level === 3 ? 21 : 19);
      curChildren.push(new Paragraph({
        spacing: { before: 160, after: 50 },
        keepNext: true,
        children: createRuns(m[2], font, { bold: true, size: sz })
      }));
      continue;
    }

    if (l.startsWith('|')) {
      const t = [];
      while (i < md.length && md[i].startsWith('|')) {
        t.push(md[i]);
        i++;
      }
      i--;
      const colCount = t[0].trim().replace(/^\||\|$/g, '').split('|').length;
      if (colCount >= 4) {
        ensureMode('1col');
        curChildren.push(makeThreeLineTable(t, FULL_W, font));
        flushSection('2col');
      } else {
        ensureMode('2col');
        curChildren.push(makeThreeLineTable(t, Math.floor((FULL_W - COL_SPACE) / 2), font));
      }
      continue;
    }

    ensureMode('2col');
    if ((m = l.match(/^(\s*)- (.+)$/))) {
      const lvl = m[1].length >= 2 ? 1 : 0;
      curChildren.push(new Paragraph({
        alignment: AlignmentType.JUSTIFIED,
        spacing: { before: 20, after: 20, line: LINE_SP },
        indent: { left: lvl ? 460 : 280, hanging: 180 },
        children: [new TextRun({ text: lvl ? '◦ ' : '• ', font, size: BODY_SZ }), ...createRuns(m[2], font, { size: BODY_SZ })]
      }));
      continue;
    }

    if ((m = l.match(/^(\s*)(\d+)\. (.+)$/))) {
      curChildren.push(new Paragraph({
        alignment: AlignmentType.JUSTIFIED,
        spacing: { before: 20, after: 20, line: LINE_SP },
        indent: { left: 280, hanging: 200 },
        children: [new TextRun({ text: `${m[2]}. `, font, size: BODY_SZ }), ...createRuns(m[3], font, { size: BODY_SZ })]
      }));
      continue;
    }

    curChildren.push(new Paragraph({
      alignment: AlignmentType.JUSTIFIED,
      spacing: { before: 0, after: 0, line: LINE_SP },
      indent: { firstLine: 320 },
      children: createRuns(l, font, { size: BODY_SZ })
    }));
  }

  flushSection('2col');

  const docSections = sections.map((sc, idx) => {
    const props = {
      page: {
        size: { width: PAGE_W, height: PAGE_H },
        margin: { top: MAR_TB, bottom: MAR_TB, left: MAR_LR, right: MAR_LR }
      }
    };
    if (idx > 0) props.type = SectionType.CONTINUOUS;
    if (sc.mode === '2col') props.column = { count: 2, space: COL_SPACE, separate: false };
    return {
      properties: props,
      footers: {
        default: new Footer({
          children: [new Paragraph({
            alignment: AlignmentType.CENTER,
            children: [new TextRun({ children: [PageNumber.CURRENT], font, size: 18 })]
          })]
        })
      },
      children: sc.children
    };
  });

  const doc = new Document({ sections: docSections });
  doc.Settings.root.push(new XmlComponent('w:doNotAutoCompressPictures'));
  return Packer.toBuffer(doc);
}

module.exports = {
  buildPaperBuffer,
  preprocessMarkdown,
  createRuns,
  resolveImageSpec
};
