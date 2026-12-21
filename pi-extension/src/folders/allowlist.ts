import { readdirSync, realpathSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { basename, join, resolve as resolvePath, sep } from "node:path";
import { loadConfig, saveConfig } from "../config.js";

export interface FolderEntry {
  name: string;
  path: string;
}

export interface ListSubdirectoriesResult {
  path: string | null;
  entries: FolderEntry[];
}

function expandInputPath(inputPath: string): string {
  const trimmed = inputPath.trim();
  if (!trimmed) {
    throw new Error("Path is required");
  }
  if (trimmed === "~") return homedir();
  if (trimmed.startsWith("~/")) return join(homedir(), trimmed.slice(2));
  return resolvePath(trimmed);
}

/**
 * Resolves `inputPath` to its canonical realpath and verifies it is an existing directory.
 */
export function canonicalizeRoot(inputPath: string): string {
  const expanded = expandInputPath(inputPath);
  const resolved = realpathSync(expanded);
  const stat = statSync(resolved);
  if (!stat.isDirectory()) {
    throw new Error(`Path is not a directory: ${inputPath}`);
  }
  return resolved;
}

/**
 * Verifies that `targetPath` resolves to an existing directory inside one of `allowedRoots`.
 * Fail-closed: an empty allowlist always throws.
 */
export function assertAllowedPath(targetPath: string, allowedRoots: string[]): string {
  if (!Array.isArray(allowedRoots) || allowedRoots.length === 0) {
    throw new Error("No allowed roots configured. Use /remote-pi allow-root <path> to add one.");
  }

  const resolved = canonicalizeRoot(targetPath);

  const canonicalRoots: string[] = [];
  for (const root of allowedRoots) {
    try {
      canonicalRoots.push(canonicalizeRoot(root));
    } catch {
      // Skip stale/non-existent roots defensively.
    }
  }

  const allowed = canonicalRoots.some(
    (root) => resolved === root || resolved.startsWith(root + sep),
  );
  if (!allowed) {
    throw new Error(`Path is outside allowed roots: ${resolved}`);
  }
  return resolved;
}

/**
 * Lists immediate subdirectories inside `targetPath` (validated against `allowedRoots`).
 * If `targetPath` is omitted or empty, returns the configured `allowedRoots`.
 */
export function listSubdirectories(
  targetPath: string | undefined,
  allowedRoots: string[],
): ListSubdirectoriesResult {
  if (!targetPath || !targetPath.trim()) {
    return {
      path: null,
      entries: allowedRoots.map((root) => ({
        name: basename(root) || root,
        path: root,
      })),
    };
  }

  const resolved = assertAllowedPath(targetPath, allowedRoots);
  const dirents = readdirSync(resolved, { withFileTypes: true });
  const entries: FolderEntry[] = [];

  for (const dirent of dirents) {
    if (dirent.name.startsWith(".")) continue;
    if (dirent.name === "node_modules") continue;
    if (!dirent.isDirectory()) continue;
    entries.push({
      name: dirent.name,
      path: join(resolved, dirent.name),
    });
  }

  entries.sort((a, b) => a.name.localeCompare(b.name));
  return { path: resolved, entries };
}

/** Reads `allowed_roots` from remote-pi user config. Defaults to `[]` (fail-closed). */
export function getAllowedRoots(): string[] {
  const cfg = loadConfig();
  if (!Array.isArray(cfg.allowed_roots)) return [];
  return cfg.allowed_roots.filter((r): r is string => typeof r === "string" && r.length > 0);
}

/** Canonicalizes and adds a directory root to user config (idempotent). */
export function addAllowedRoot(inputPath: string): string {
  const canonical = canonicalizeRoot(inputPath);
  const current = getAllowedRoots();
  if (!current.includes(canonical)) {
    saveConfig({ allowed_roots: [...current, canonical] });
  }
  return canonical;
}

/** Removes a directory root from user config. Falls back to raw input for stale paths. */
export function removeAllowedRoot(inputPath: string): { removed: boolean; root: string } {
  let target = inputPath.trim();
  if (!target) {
    throw new Error("Path is required");
  }
  try {
    target = canonicalizeRoot(target);
  } catch {
    // Allow removing a previously added root even if the folder was deleted.
  }

  const current = getAllowedRoots();
  const next = current.filter((r) => r !== target);
  if (next.length === current.length) {
    return { removed: false, root: target };
  }
  saveConfig({ allowed_roots: next });
  return { removed: true, root: target };
}
