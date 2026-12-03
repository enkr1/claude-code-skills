#!/usr/bin/env node
// threads installer for a skill linked or copied into ~/.claude/skills: adds its UserPromptSubmit and PreCompact hooks to ~/.claude/settings.json.
// A plugin install skips this, since the plugin's hooks/hooks.json wires the same two hooks from a path that survives plugin updates.

import { homedir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { readFile, writeFile, copyFile, mkdir } from 'node:fs/promises';

const here = dirname(fileURLToPath(import.meta.url));
const settingsPath = join(homedir(), '.claude', 'settings.json');
const hooks = {
  UserPromptSubmit: { script: 'user-prompt-submit.mjs', timeout: 10, statusMessage: 'threads: recalling open threads...' },
  PreCompact: { script: 'pre-compact.mjs', timeout: 5 },
};

async function main() {
  if (/[\\/]plugins[\\/](cache|marketplaces)[\\/]/.test(here)) {
    console.log('threads: plugin install, whose hooks/hooks.json already wires both hooks. Nothing to do.');
    return;
  }

  let settings = {};
  let existed = true;
  try {
    settings = JSON.parse(await readFile(settingsPath, 'utf8'));
  } catch (err) {
    if (err.code !== 'ENOENT') throw new Error(`${settingsPath} is unreadable, left untouched: ${err.message}`);
    existed = false;
    await mkdir(dirname(settingsPath), { recursive: true });
  }

  settings.hooks ??= {};
  const added = [];
  for (const [event, { script, ...options }] of Object.entries(hooks)) {
    settings.hooks[event] ??= [];
    const already = settings.hooks[event].some((group) =>
      (group.hooks ?? []).some((h) => (h.command ?? '').includes('threads')),
    );
    if (already) continue;
    const command = `"${process.execPath}" "${join(here, 'hooks', script)}"`; // the node that ran this installer
    settings.hooks[event].push({ hooks: [{ type: 'command', command, ...options }] });
    added.push(event);
  }
  if (added.length === 0) {
    console.log('threads: hooks already installed.');
    return;
  }

  if (existed) await copyFile(settingsPath, `${settingsPath}.threads-bak`);
  await writeFile(settingsPath, `${JSON.stringify(settings, null, 2)}\n`);
  JSON.parse(await readFile(settingsPath, 'utf8')); // validate

  console.log(`threads: added ${added.join(' and ')} to ~/.claude/settings.json`);
  if (existed) console.log(`threads: backup at ${settingsPath}.threads-bak`);
  console.log('threads: restart Claude Code to activate.');
}

main().catch((err) => {
  console.error('threads: install failed:', err.message);
  process.exit(1);
});
