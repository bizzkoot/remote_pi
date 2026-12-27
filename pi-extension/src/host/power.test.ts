import { describe, expect, test } from "vitest";
import {
  detectShutdownMethod,
  handleHostShutdown,
  SHUTDOWN_ASCRIPT,
  SHUTDOWN_DELAY_MS,
  SHUTDOWN_PERMISSION_HINT,
  type ExecFn,
  type ShutdownMethod,
} from "./power.js";
import type { ServerMessage } from "../protocol/types.js";

function harness(opts: { method?: ShutdownMethod | null; execOk?: boolean } = {}) {
  const sent: ServerMessage[] = [];
  const execCalls: Array<{ file: string; args: string[] }> = [];
  let abortTurn = 0;
  let scheduled: { fn: () => void; ms: number } | null = null;

  handleHostShutdown((m) => sent.push(m), "req-1", {
    exec: (file, args) => {
      execCalls.push({ file, args });
      return Promise.resolve({ ok: opts.execOk ?? true });
    },
    detect: async () => (opts.method === undefined ? "sudo" : opts.method),
    abortTurn: () => {
      abortTurn += 1;
    },
    schedule: (fn, ms) => {
      scheduled = { fn, ms };
    },
  });

  return {
    sent,
    execCalls,
    get abortTurn() { return abortTurn; },
    get scheduled() { return scheduled; },
  };
}

const flush = () => new Promise<void>((r) => setImmediate(r));

describe("plan/74 — host_shutdown", () => {
  test("sudo path: ACKs action_ok, then aborts and runs shutdown -h now", async () => {
    const h = harness({ method: "sudo" });
    await flush();

    expect(h.sent).toEqual([
      { type: "action_ok", in_reply_to: "req-1", action: "host_shutdown" },
    ]);
    expect(h.execCalls).toEqual([]);
    expect(h.scheduled?.ms).toBe(SHUTDOWN_DELAY_MS);

    h.scheduled!.fn();
    expect(h.abortTurn).toBe(1);
    expect(h.execCalls).toEqual([
      { file: "sudo", args: ["-n", "/sbin/shutdown", "-h", "now"] },
    ]);
    await flush();
  });

  test("osascript path: keeps the no-sudo fallback", async () => {
    const h = harness({ method: "osascript" });
    await flush();
    expect(h.sent[0]).toMatchObject({ type: "action_ok" });
    h.scheduled!.fn();
    expect(h.execCalls).toEqual([
      { file: "osascript", args: ["-e", SHUTDOWN_ASCRIPT] },
    ]);
    await flush();
  });

  test("no method available → action_error with the sudoers hint, no exec", async () => {
    const h = harness({ method: null });
    await flush();
    expect(h.sent).toEqual([
      {
        type: "action_error",
        in_reply_to: "req-1",
        action: "host_shutdown",
        error: SHUTDOWN_PERMISSION_HINT,
      },
    ]);
    expect(h.execCalls).toEqual([]);
    expect(h.scheduled).toBeNull();
    expect(h.abortTurn).toBe(0);
  });

  test("an exec failure after the ACK does not throw or reply twice", async () => {
    const h = harness({ method: "sudo", execOk: false });
    await flush();
    h.scheduled!.fn();
    await flush();
    expect(h.sent).toHaveLength(1);
  });

  test("abortTurn throwing does not prevent the shutdown exec", async () => {
    const sent: ServerMessage[] = [];
    const execCalls: Array<{ file: string; args: string[] }> = [];
    let fn: (() => void) | null = null;
    handleHostShutdown((m) => sent.push(m), "req-2", {
      exec: (file, args) => {
        execCalls.push({ file, args });
        return Promise.resolve({ ok: true });
      },
      detect: async () => "sudo",
      abortTurn: () => {
        throw new Error("no active ctx");
      },
      schedule: (f) => {
        fn = f;
      },
    });
    await flush();
    fn!();
    expect(execCalls).toHaveLength(1);
  });

  test("detectShutdownMethod probes sudo first, then osascript, else null", async () => {
    const results: Record<string, boolean> = {};
    const exec = (file: string): Promise<{ ok: boolean }> =>
      Promise.resolve({ ok: results[file] ?? false });

    results.sudo = true;
    results.osascript = true;
    expect(await detectShutdownMethod(exec as ExecFn)).toBe("sudo");

    results.sudo = false;
    expect(await detectShutdownMethod(exec as ExecFn)).toBe("osascript");

    results.osascript = false;
    expect(await detectShutdownMethod(exec as ExecFn)).toBeNull();
  });
});
