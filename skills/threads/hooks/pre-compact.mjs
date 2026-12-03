#!/usr/bin/env node
// threads PreCompact hook: deletes this chat's emit stamp so the first turn after a compaction recalls the open threads the compaction cut from context.

import { join } from 'node:path';
import { rmSync } from 'node:fs';
import { STAMP_DIR } from '../src/stamp.mjs';

let raw = '';
process.stdin.setEncoding('utf8');
process.stdin.on('data', (chunk) => (raw += chunk));
process.stdin.on('end', () => {
  try {
    const sid = JSON.parse(raw).session_id;
    if (!/^[\w-]+$/.test(sid ?? '')) throw new Error(`no usable session_id on stdin: ${JSON.stringify(sid)}`);
    rmSync(join(STAMP_DIR, sid), { force: true });
  } catch (err) {
    process.stderr.write(`threads: emit stamp not cleared, so open threads come back only when they next change: ${err.message}\n`);
    process.exit(1);
  }
});
