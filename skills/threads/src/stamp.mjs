import { homedir } from 'node:os';
import { join } from 'node:path';

export const STAMP_DIR = join(homedir(), '.claude', '.threads-emitted');
