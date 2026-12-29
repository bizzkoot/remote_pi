import { existsSync, mkdirSync, readFileSync, realpathSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, isAbsolute, join, resolve as resolvePath } from "node:path";
import { daemonIdForCwd } from "./id.js";
import { defaultAgentName } from "../session/local_config.js";
import { remotePiRoot } from "../paths.js";

/**
 * The global daemon registry: which working directories are promoted to
 * always-on daemons under the supervisor.
 *
 * Schema rationale (decision Q in plan/26): the registry stores **only**
 * `cwd` per entry. Everything else (agent_name, auto_start_relay, etc.)
 * is the cwd's local config at `<cwd>/.pi/remote-pi/config.json` — single
 * source of truth, no duplication. The daemon `id` is *derived* from cwd
 * via `daemonIdForCwd`, never persisted.
 *
 * Cwds are always normalized to an **absolute realpath** before storage.
 * A user typing `/remote-pi create ~/Movies` or `/remote-pi create .`
 * results in the same entry as `/remote-pi create /Users/x/Movies` — no
 * surprise duplicates, symlinks collapse correctly.
 */

/** Resolved at call time so tests can override via `REMOTE_PI_HOME`. The
 *  prod path is always `~/.pi/remote/daemons.json`. */
function registryPathInternal(): string {
  const root = remotePiRoot();
  return join(root, ".pi", "remote", "daemons.json");
}

export interface DaemonEntry {
  /** Optional explicit daemon id (for multiple daemons sharing the same cwd).
   *  Legacy entries omit this and derive the id via `daemonIdForCwd(cwd)`. */
  id?: string;
  /** Absolute realpath of the cwd this daemon manages. */
  cwd: string;
  /**
   * Display name (mesh `agent_name`). Persisted here because the supervisor
   * now injects the daemon's config via `REMOTE_PI_DIRECT_CONFIG` at spawn
   * instead of reading a per-cwd `.pi/remote-pi/config.json`. Legacy entries
   * (cwd only) fall back to `defaultAgentName(cwd)`.
   */
  name?: string;
}

export interface DaemonRegistry {
  daemons: DaemonEntry[];
}

/**
 * Normalizes a user-provided path: expands `~`/`~/...`, resolves relative
 * components against `process.cwd()`, and runs `realpath` to canonicalize
 * symlinks. Throws if the resulting path doesn't exist on disk.
 *
 * `/remote-pi create` always stores normalized paths so two registrations
 * of the same logical folder via different aliases produce a single entry.
 */
export function normalizeCwd(input: string): string {
  if (!input || !input.trim()) {
    throw new Error("cwd is required");
  }
  let p = input.trim();
  // Expand `~` / `~/relative`. Shell wouldn't expand inside slash command args.
  if (p === "~") p = homedir();
  else if (p.startsWith("~/")) p = join(homedir(), p.slice(2));
  if (!isAbsolute(p)) p = resolvePath(process.cwd(), p);
  // realpath canonicalizes symlinks + throws if path doesn't exist.
  return realpathSync(p);
}

/** Reads the registry, returning an empty one when the file is absent. */
export function loadRegistry(): DaemonRegistry {
  if (!existsSync(registryPathInternal())) return { daemons: [] };
  try {
    const raw = readFileSync(registryPathInternal(), "utf8");
    const parsed = JSON.parse(raw) as unknown;
    if (!parsed || typeof parsed !== "object") return { daemons: [] };
    const arr = (parsed as { daemons?: unknown }).daemons;
    if (!Array.isArray(arr)) return { daemons: [] };
    const daemons: DaemonEntry[] = [];
    for (const item of arr) {
      if (!item || typeof item !== "object") continue;
      const cwd = (item as { cwd?: unknown }).cwd;
      if (typeof cwd === "string" && cwd.length > 0) {
        const rawId = (item as { id?: unknown }).id;
        const rawName = (item as { name?: unknown }).name;
        const entry: DaemonEntry = { cwd };
        if (typeof rawId === "string" && rawId.length > 0) entry.id = rawId;
        if (typeof rawName === "string" && rawName.length > 0) entry.name = rawName;
        daemons.push(entry);
      }
    }
    return { daemons };
  } catch {
    return { daemons: [] };
  }
}

export function saveRegistry(reg: DaemonRegistry): void {
  mkdirSync(dirname(registryPathInternal()), { recursive: true });
  writeFileSync(registryPathInternal(), JSON.stringify(reg, null, 2) + "\n");
}

/**
 * Adds a daemon entry. Refuses duplicates (same normalized cwd already
 * present). Returns the derived id + normalized cwd so the caller can
 * report it back to the user.
 */
export function addDaemon(rawCwd: string, name?: string): { id: string; cwd: string; name: string } {
  const cwd = normalizeCwd(rawCwd);
  const reg = loadRegistry();
  if (reg.daemons.some((d) => d.cwd === cwd)) {
    throw new Error(`Daemon already registered for cwd: ${cwd}`);
  }
  // Always persist a name (the registry is the source of truth now that the
  // supervisor injects config via env instead of a local config file).
  const resolvedName = name?.trim() || defaultAgentName(cwd);
  reg.daemons.push({ cwd, name: resolvedName });
  saveRegistry(reg);
  return { id: daemonIdForCwd(cwd), cwd, name: resolvedName };
}

/**
 * Registers a new daemon instance even if another daemon already exists for
 * the same cwd. Reuses the folder name for the first instance and appends
 * `#2`, `#3`, ... for additional instances.
 */
export function addDaemonInstance(
  rawCwd: string,
  name?: string,
): { id: string; cwd: string; name: string } {
  const cwd = normalizeCwd(rawCwd);
  const reg = loadRegistry();
  const baseName = name?.trim() || defaultAgentName(cwd);
  const sameCwd = reg.daemons.filter((d) => d.cwd === cwd);
  if (sameCwd.length === 0) {
    const id = daemonIdForCwd(cwd);
    reg.daemons.push({ id, cwd, name: baseName });
    saveRegistry(reg);
    return { id, cwd, name: baseName };
  }
  const usedNames = new Set(reg.daemons.map((d) => d.name ?? defaultAgentName(d.cwd)));
  let n = 2;
  while (usedNames.has(`${baseName}#${n}`)) n += 1;
  const resolvedName = `${baseName}#${n}`;
  const id = `${daemonIdForCwd(cwd)}-${n}`;
  reg.daemons.push({ id, cwd, name: resolvedName });
  saveRegistry(reg);
  return { id, cwd, name: resolvedName };
}

/**
 * Removes the daemon entry whose id matches `id`. Returns the
 * removed cwd (if any). Does NOT touch the cwd's local config — `create`
 * the same cwd later restores the registration idempotently.
 */
export function removeDaemon(id: string): { removed: boolean; cwd?: string } {
  const reg = loadRegistry();
  const idx = reg.daemons.findIndex((d) => (d.id ?? daemonIdForCwd(d.cwd)) === id);
  if (idx === -1) return { removed: false };
  const [removed] = reg.daemons.splice(idx, 1);
  saveRegistry(reg);
  return { removed: true, cwd: removed!.cwd };
}

/** Snapshot of all registered daemons with ids. Order matches the
 *  file's insertion order — first-registered first. */
export function listDaemons(): Array<{ id: string; cwd: string; name: string }> {
  return loadRegistry().daemons.map((d) => ({
    id: d.id ?? daemonIdForCwd(d.cwd),
    cwd: d.cwd,
    // Legacy entries (cwd only) fall back to the folder-derived name so a
    // daemon is never nameless. New entries already carry an explicit name.
    name: d.name ?? defaultAgentName(d.cwd),
  }));
}

/**
 * One-shot migration: backfill `name` (folder-derived) into legacy entries
 * that predate the name field, persisting the change to `daemons.json`.
 * Idempotent — writes only when something was missing. Returns how many
 * entries were backfilled. The supervisor runs this on start.
 */
export function migrateRegistryNames(): number {
  const reg = loadRegistry();
  let changed = 0;
  for (const d of reg.daemons) {
    if (!d.name) {
      d.name = defaultAgentName(d.cwd);
      changed++;
    }
  }
  if (changed > 0) saveRegistry(reg);
  return changed;
}

/** Test/diag-only: returns the on-disk path. Exported so tests can poke
 *  at it (e.g. tmpdir override is done via env, but for now the path is
 *  hardcoded to ~/.pi/remote/daemons.json). */
export function registryPath(): string {
  return registryPathInternal();
}
