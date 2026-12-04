/**
 * Zero-dependency terminal UI helpers aligned with common/lib/ps/Tui.ps1.
 */

import readline from 'node:readline/promises';
import { stdin as input, stdout as output } from 'node:process';

const USE_COLOR = Boolean(output.isTTY && !process.env.NO_COLOR);
const C = {
  cyan: USE_COLOR ? '\x1b[36m' : '',
  green: USE_COLOR ? '\x1b[32m' : '',
  yellow: USE_COLOR ? '\x1b[33m' : '',
  red: USE_COLOR ? '\x1b[31m' : '',
  gray: USE_COLOR ? '\x1b[90m' : '',
  white: USE_COLOR ? '\x1b[97m' : '',
  reset: USE_COLOR ? '\x1b[0m' : '',
};

function cprint(text, color = 'white') {
  const prefix = C[color] || '';
  const suffix = prefix ? C.reset : '';
  console.log(`${prefix}${text}${suffix}`);
}

export function tuiBanner(title, width = 64) {
  const bar = '='.repeat(width);
  const padLeft = Math.max(0, Math.floor((width - title.length) / 2));
  const centered = ' '.repeat(padLeft) + title;
  cprint(bar, 'cyan');
  cprint(centered, 'cyan');
  cprint(bar, 'cyan');
}

export function tuiStep(message) {
  cprint(`  -> ${message}`, 'cyan');
}

export function tuiInfo(message) {
  cprint(`  [+] ${message}`, 'green');
}

export function tuiWarn(message) {
  cprint(`  [!] ${message}`, 'yellow');
}

export function tuiErr(message) {
  cprint(`  [X] ${message}`, 'red');
}

export function tuiDashboard(sectionTitle, items) {
  cprint(`【 ${sectionTitle} 】`, 'white');
  for (const item of items) {
    const label = String(item.label ?? '').padEnd(12);
    const value = item.value ?? '';
    cprint(`  - ${label}: ${value}`, item.color || 'gray');
  }
  cprint('-'.repeat(64), 'gray');
}

export async function tuiPrompt(prompt, defaultValue = '') {
  const rl = readline.createInterface({ input, output });
  try {
    const label = defaultValue ? `${prompt} [預設: ${defaultValue}]: ` : `${prompt}: `;
    const ans = (await rl.question(label)).trim();
    return ans || defaultValue;
  } finally {
    rl.close();
  }
}

export async function tuiConfirm(prompt, defaultYes = true) {
  const hint = defaultYes ? 'Y/n' : 'y/N';
  const ans = (await tuiPrompt(`${prompt} [${hint}]`)).toLowerCase();
  if (!ans) return defaultYes;
  return ans.startsWith('y');
}
