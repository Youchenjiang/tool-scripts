#!/usr/bin/env node

/**
 * Markdown Toolkit CLI
 * 
 * Commands:
 *   txt-to-md    Convert TXT files / ebooks to structured Markdown
 *   html-to-md   Convert HTML files / markup to clean Markdown
 *   extract-code Extract fenced code blocks from Markdown files
 *   toc          Generate or update Table of Contents in Markdown files
 */

const toolkit = require('../src/index');

function parseArgs(args) {
  const options = {};
  const positional = [];

  for (let i = 0; i < args.length; i++) {
    const arg = args[i];
    if (arg.startsWith('--')) {
      const eqIdx = arg.indexOf('=');
      if (eqIdx !== -1) {
        const key = arg.slice(2, eqIdx);
        const val = arg.slice(eqIdx + 1);
        options[key] = val;
      } else {
        const key = arg.slice(2);
        if (i + 1 < args.length && !args[i + 1].startsWith('-')) {
          options[key] = args[i + 1];
          i++;
        } else {
          options[key] = true;
        }
      }
    } else if (arg.startsWith('-')) {
      const key = arg.slice(1);
      if (i + 1 < args.length && !args[i + 1].startsWith('-')) {
        options[key] = args[i + 1];
        i++;
      } else {
        options[key] = true;
      }
    } else {
      positional.push(arg);
    }
  }

  return { options, positional };
}

function printHelp() {
  console.log(`
Markdown Toolkit CLI
====================
實用 Markdown 綜合處理工具箱

用法 (Usage):
  mdtool <command> [options]
  node bin/cli.js <command> [options]

指令 (Commands):
  txt-to-md     將純文字 TXT 檔轉換為排版精美的 Markdown
  html-to-md    將網頁 HTML 清洗並轉換為乾淨的 Markdown
  extract-code  從 Markdown 筆記中提取所有程式碼區塊存成檔案
  toc           自動為 Markdown 檔案產製或更新目錄（Table of Contents）

範例 (Examples):
  # 1. TXT 轉 Markdown
  node bin/cli.js txt-to-md --input=book.txt --output=book.md --title="書名" --author="作者"

  # 2. HTML 轉 Markdown
  node bin/cli.js html-to-md --input=article.html --output=article.md

  # 3. 提取 Markdown 程式碼區塊
  node bin/cli.js extract-code --input=notes.md --output-dir=./extracted_code

  # 4. 生成或更新 Markdown 目錄
  node bin/cli.js toc --input=document.md
`);
}

async function main() {
  const rawArgs = process.argv.slice(2);
  if (rawArgs.length === 0 || rawArgs.includes('--help') || rawArgs.includes('-h')) {
    printHelp();
    process.exit(0);
  }

  const command = rawArgs[0];
  const { options, positional } = parseArgs(rawArgs.slice(1));

  const input = options.input || options.i || positional[0];
  const output = options.output || options.o || positional[1];

  switch (command) {
    case 'txt-to-md': {
      if (!input) {
        console.error('錯誤：請指定輸入檔案 --input=<path>');
        process.exit(1);
      }
      const res = toolkit.txtToMd(input, output, {
        title: options.title,
        author: options.author,
        publisher: options.publisher,
        isbn: options.isbn,
        splitParagraphs: options['split-paragraphs'] !== 'false',
        maxParagraphChars: parseInt(options['max-chars'] || options['maxParagraphChars'] || '80', 10),
        includeToc: options.toc !== 'false',
        frontmatter: options.frontmatter !== 'false',
      });
      console.log(`✔ 轉換成功：${res.outputPath}`);
      console.log(`  章節數：${res.sectionCount}`);
      console.log(`  文字量：${res.characterCount} 字`);
      break;
    }

    case 'html-to-md': {
      if (!input) {
        console.error('錯誤：請指定輸入檔案 --input=<path>');
        process.exit(1);
      }
      const res = toolkit.htmlToMd(input, output);
      console.log(`✔ 轉換成功：${res.outputPath}`);
      console.log(`  總字數：${res.characterCount} 字`);
      break;
    }

    case 'extract-code': {
      if (!input) {
        console.error('錯誤：請指定輸入檔案 --input=<path>');
        process.exit(1);
      }
      const outDir = options['output-dir'] || options.outDir || output;
      const res = toolkit.extractCodeBlocks(input, outDir, {
        dryRun: options['dry-run'] === true,
      });
      console.log(`✔ 提取完成：從 ${input} 提取了 ${res.extractedCount} 個代碼區塊`);
      res.blocks.forEach(b => {
        console.log(`  - [${b.language || 'text'}] -> ${b.savedPath}`);
      });
      break;
    }

    case 'toc': {
      if (!input) {
        console.error('錯誤：請指定輸入檔案 --input=<path>');
        process.exit(1);
      }
      const res = toolkit.insertOrUpdateToc(input, {
        minDepth: parseInt(options['min-depth'] || '2', 10),
        maxDepth: parseInt(options['max-depth'] || '4', 10),
        dryRun: options['dry-run'] === true,
      });
      console.log(`✔ 目錄更新成功：${res.markdownPath}`);
      console.log(`  共索引 ${res.headingsCount} 個標題`);
      break;
    }

    default:
      console.error(`未知指令：${command}`);
      printHelp();
      process.exit(1);
  }
}

if (require.main === module) {
  main();
}
