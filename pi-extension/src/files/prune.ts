import { readdirSync, statSync, unlinkSync } from "node:fs";
import { join } from "node:path";

export const DEFAULT_FILES_MAX_AGE_MS = 60 * 60 * 1000; // 1 hour
export const DEFAULT_PRUNE_INTERVAL_MS = 60 * 60 * 1000; // 1 hour

/**
 * Delete regular files inside `<cwd>/.pi/files` whose mtime is older than
 * `maxAgeMs`. Silently ignores missing directories or individual unlink errors.
 * Returns the number of deleted files.
 */
export function prunePiFiles(
  cwd: string,
  maxAgeMs: number = DEFAULT_FILES_MAX_AGE_MS,
  nowMs: number = Date.now(),
): number {
  const dir = join(cwd, ".pi", "files");
  let entries: string[];
  try {
    entries = readdirSync(dir);
  } catch {
    return 0;
  }
  const cutoff = nowMs - maxAgeMs;
  let removed = 0;
  for (const name of entries) {
    const fullPath = join(dir, name);
    try {
      const st = statSync(fullPath);
      if (!st.isFile()) continue;
      if (st.mtimeMs < cutoff) {
        unlinkSync(fullPath);
        removed += 1;
      }
    } catch {
      // Best-effort: skip files that disappear or cannot be unlinked.
    }
  }
  return removed;
}

/**
 * Run an immediate prune and schedule hourly TTL cleanups for `<cwd>/.pi/files`.
 * Uses `.unref()` so the timer never keeps the Node process alive on exit.
 */
export function startFilesPruner(
  cwd: string,
  intervalMs: number = DEFAULT_PRUNE_INTERVAL_MS,
  maxAgeMs: number = DEFAULT_FILES_MAX_AGE_MS,
): () => void {
  try {
    prunePiFiles(cwd, maxAgeMs);
  } catch {
    // best-effort
  }
  const timer = setInterval(() => {
    try {
      prunePiFiles(cwd, maxAgeMs);
    } catch {
      // best-effort
    }
  }, intervalMs);
  timer.unref?.();
  return () => clearInterval(timer);
}
