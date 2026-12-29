import { homedir } from "node:os";
import { join } from "node:path";

/**
 * Root that holds `.pi/remote` — `REMOTE_PI_HOME` overrides `$HOME` so tests
 * and CI never read or write the developer's real config / identity /
 * registry / pairing store. Resolved PER CALL (never cached at module load) so
 * an override set after import still takes effect.
 */
export function remotePiRoot(): string {
  return process.env["REMOTE_PI_HOME"] || homedir();
}

/** `~/.pi/remote` (or `$REMOTE_PI_HOME/.pi/remote`). */
export function piRemoteDir(): string {
  return join(remotePiRoot(), ".pi", "remote");
}
