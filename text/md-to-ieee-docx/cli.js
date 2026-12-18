#!/usr/bin/env node
const fs = require('fs');
const path = require('path');
const { buildPaperBuffer } = require('./src/builder');

function printHelp() {
  console.log(`md-to-ieee-docx - Convert Markdown to IEEE two-column Word (.docx)

Usage:
  node cli.js <input.md | source_dir> [options]
  node cli.js <source_dir> [full|reply] [output.docx]

Options:
  -i, --input <path>      Input Markdown file or directory containing proposal.md
  -o, --out <path>        Output .docx path (default: <input_name>_IEEE.docx)
  -m, --mode <full|reply> Handle <!--SUPP--> blocks (default: full)
  -s, --subtitle <text>   Optional subtitle below the main title
  -a, --abstract <text>   Optional abstract paragraph placed before body
      --zh-font <name>    Chinese font (default: DFKai-SB)
  -h, --help              Show this help message`);
}

function parseArgs(argv) {
  const args = argv.slice(2);
  const opts = {
    input: null,
    out: null,
    mode: 'full',
    subtitle: '',
    abstract: '',
    zhFont: 'DFKai-SB',
    help: false
  };
  const pos = [];
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (a === '-h' || a === '--help') opts.help = true;
    else if (a === '-i' || a === '--input') opts.input = args[++i];
    else if (a === '-o' || a === '--out') opts.out = args[++i];
    else if (a === '-m' || a === '--mode') opts.mode = args[++i];
    else if (a === '-s' || a === '--subtitle') opts.subtitle = args[++i];
    else if (a === '-a' || a === '--abstract') opts.abstract = args[++i];
    else if (a === '--zh-font') opts.zhFont = args[++i];
    else pos.push(a);
  }
  if (!opts.input && pos[0]) opts.input = pos[0];
  if (pos[1] && (pos[1] === 'full' || pos[1] === 'reply')) opts.mode = pos[1];
  else if (!opts.out && pos[1]) opts.out = pos[1];
  if (!opts.out && pos[2]) opts.out = pos[2];
  return opts;
}

async function main() {
  const opts = parseArgs(process.argv);
  if (opts.help || !opts.input) {
    printHelp();
    process.exit(opts.help ? 0 : 1);
  }

  const resolved = path.resolve(opts.input);
  let mdFile = resolved;
  let baseDir = path.dirname(resolved);
  if (fs.existsSync(resolved) && fs.statSync(resolved).isDirectory()) {
    baseDir = resolved;
    mdFile = path.join(resolved, 'proposal.md');
  }

  if (!fs.existsSync(mdFile)) {
    console.error(`Input Markdown not found: ${mdFile}`);
    process.exit(1);
  }

  const defaultOut = path.join(
    baseDir,
    `${path.basename(mdFile, path.extname(mdFile))}_IEEE.docx`
  );
  const outPath = path.resolve(opts.out || defaultOut);
  const raw = fs.readFileSync(mdFile, 'utf8');
  const buf = await buildPaperBuffer(raw, {
    baseDir,
    mode: opts.mode,
    zhFont: opts.zhFont,
    subtitle: opts.subtitle,
    abstract: opts.abstract
  });

  fs.writeFileSync(outPath, buf);
  console.log(`ok ${outPath} ${buf.length}`);
}

main().catch(err => {
  console.error(err);
  process.exit(1);
});
