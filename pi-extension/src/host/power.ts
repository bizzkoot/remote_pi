/**
 * Plan/74 — "Shut down Mac" from the app.
 *
 * The app sends `host_shutdown` over the paired room. We probe for a working
 * power-off path BEFORE ACKing, so an unpermitted host answers `action_error`
 * (visible in the app) instead of a silent no-op. On success we reply, cancel
 * the in-flight turn and power off.
 *
 * Two paths, first that works wins:
 *   - `sudo -n /sbin/shutdown -h now` — the only reliable one under the launchd
 *     daemon (no GUI → no Automation consent prompt); needs the one-time
 *     sudoers line in SHUTDOWN_PERMISSION_HINT.
 *   - `osascript` System Events `shut down` — zero setup when Pi runs in a
 *     terminal that has been granted Automation, but a headless daemon can
 *     never be granted it.
 */
import { execFile } from "node:child_process";
import type { ServerMessage } from "../protocol/types.js";

export const SHUTDOWN_ASCRIPT = 'tell application "System Events" to shut down';
/** Benign System Events query — same Automation TCC check, no power-off. */
export const ASCRIPT_PROBE =
  'tell application "System Events" to get name of first process';
/** Give the action_ok frame time to hit the socket before abort + exec. */
export const SHUTDOWN_DELAY_MS = 150;
export const PROBE_TIMEOUT_MS = 3_000;
/**
 * macOS reopens every app that was running at shutdown from loginwindow's
 * ByHost plist (`TALAppsToRelaunchAtLogin`) — the `TALLogoutSavesState` pref
 * alone is NOT honored when the power-off comes from `shutdown -h now`:
 * loginwindow rewrites the ByHost list anyway. So we empty it and lock the
 * file (`uchg`) so loginwindow can't rewrite it. macOS 27+ moved the list to a
 * Group Containers file — cleared + locked the same way. Same recipe as
 * jnoxon/app-amnesia (proven against recent macOS).
 */
export const SESSION_RESTORE_PREP_SH =
  'B="$HOME/Library/Preferences/ByHost"; ' +
  'for f in "$B"/com.apple.loginwindow.*.plist; do [ -e "$f" ] && chflags nouchg "$f"; done; ' +
  'defaults -currentHost write com.apple.loginwindow TALAppsToRelaunchAtLogin -array; ' +
  'for f in "$B"/com.apple.loginwindow.*.plist; do [ -e "$f" ] && chflags uchg "$f"; done; ' +
  'G="$HOME/Library/Group Containers/group.com.apple.loginwindow.persistent-apps/persistantApps"; ' +
  '[ -e "$G" ] && chflags nouchg "$G" && : > "$G" && chflags uchg "$G"; true';
/**
 * macOS replays the session (all open apps/windows) at next login unless
 * "reopen windows" is off. Our power-off bypasses the logout dialog, so the
 * user never gets to uncheck it — clear the relaunch list (locked), then set
 * the two documented prefs too.
 */
export const CLEAN_SHUTDOWN_PREP: ReadonlyArray<readonly [string, string[]]> = [
  ["defaults", ["write", "-g", "NSQuitAlwaysKeepsWindows", "-bool", "false"]],
  ["defaults", ["write", "com.apple.loginwindow", "TALLogoutSavesState", "-bool", "false"]],
  ["sh", ["-c", SESSION_RESTORE_PREP_SH]],
];
export const SHUTDOWN_PERMISSION_HINT =
  'Cannot power off this Mac. Run once on the Mac: ' +
  'echo "$USER ALL=(root) NOPASSWD: /sbin/shutdown" | sudo tee /etc/sudoers.d/remote-pi ' +
  "&& sudo chmod 440 /etc/sudoers.d/remote-pi";

export interface ExecResult {
  ok: boolean;
}

/** Returns ok:false on non-zero exit / ENOENT / timeout; never throws. */
export type ExecFn = (file: string, args: string[], timeoutMs?: number) => Promise<ExecResult>;

export function execFileAsync(
  file: string,
  args: string[],
  timeoutMs?: number,
): Promise<ExecResult> {
  return new Promise((resolve) => {
    execFile(file, args, timeoutMs ? { timeout: timeoutMs } : {}, (err) => {
      resolve({ ok: !err });
    });
  });
}

export type ShutdownMethod = "sudo" | "osascript";

export async function detectShutdownMethod(
  exec: ExecFn = execFileAsync,
): Promise<ShutdownMethod | null> {
  if ((await exec("sudo", ["-n", "-l", "/sbin/shutdown"], PROBE_TIMEOUT_MS)).ok) {
    return "sudo";
  }
  if ((await exec("osascript", ["-e", ASCRIPT_PROBE], PROBE_TIMEOUT_MS)).ok) {
    return "osascript";
  }
  return null;
}

export interface HostShutdownDeps {
  exec?: ExecFn;
  detect?: (exec: ExecFn) => Promise<ShutdownMethod | null>;
  /** Cancel the in-flight turn (best-effort) before the machine powers off. */
  abortTurn?: () => void;
  delayMs?: number;
  /** Test seam — defaults to setTimeout. */
  schedule?: (fn: () => void, ms: number) => void;
}

function runCommand(method: ShutdownMethod): [string, string[]] {
  return method === "sudo"
    ? ["sudo", ["-n", "/sbin/shutdown", "-h", "now"]]
    : ["osascript", ["-e", SHUTDOWN_ASCRIPT]];
}

export function handleHostShutdown(
  send: (msg: ServerMessage) => void,
  id: string,
  deps: HostShutdownDeps = {},
): void {
  const {
    exec = execFileAsync,
    detect = detectShutdownMethod,
    abortTurn = () => {},
    delayMs = SHUTDOWN_DELAY_MS,
    schedule = (fn: () => void, ms: number) => {
      setTimeout(fn, ms);
    },
  } = deps;

  void (async () => {
    const method = await detect(exec);
    if (!method) {
      send({
        type: "action_error",
        in_reply_to: id,
        action: "host_shutdown",
        error: SHUTDOWN_PERMISSION_HINT,
      });
      return;
    }

    send({ type: "action_ok", in_reply_to: id, action: "host_shutdown" });

    schedule(() => {
      try {
        abortTurn();
      } catch {
        // No active turn ctx — nothing to abort; keep going.
      }
      void (async () => {
        for (const [file, args] of CLEAN_SHUTDOWN_PREP) {
          // Best-effort: a failed pref write must not block the power-off.
          await exec(file, args, PROBE_TIMEOUT_MS);
        }
        const [file, args] = runCommand(method);
        if (!(await exec(file, args)).ok) {
          console.error(`[remote-pi] host_shutdown (${method}) failed`);
        }
      })();
    }, delayMs);
  })();
}
