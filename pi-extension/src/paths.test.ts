import { describe, expect, test } from "vitest";
import { mkdtempSync, existsSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { piRemoteDir, remotePiRoot } from "./paths.js";
import { loadConfig, saveConfig } from "./config.js";

describe("remote pi path resolution", () => {
  test("REMOTE_PI_HOME overrides $HOME, resolved per call", () => {
    const prev = process.env["REMOTE_PI_HOME"];
    const a = mkdtempSync(join(tmpdir(), "rp-paths-a-"));
    const b = mkdtempSync(join(tmpdir(), "rp-paths-b-"));
    try {
      process.env["REMOTE_PI_HOME"] = a;
      expect(remotePiRoot()).toBe(a);
      expect(piRemoteDir()).toBe(join(a, ".pi", "remote"));
      process.env["REMOTE_PI_HOME"] = b;
      expect(piRemoteDir()).toBe(join(b, ".pi", "remote"));
    } finally {
      if (prev === undefined) delete process.env["REMOTE_PI_HOME"];
      else process.env["REMOTE_PI_HOME"] = prev;
      rmSync(a, { recursive: true, force: true });
      rmSync(b, { recursive: true, force: true });
    }
  });

  test("config.json round-trips inside REMOTE_PI_HOME (never the real home)", () => {
    const prev = process.env["REMOTE_PI_HOME"];
    const home = mkdtempSync(join(tmpdir(), "rp-paths-cfg-"));
    try {
      process.env["REMOTE_PI_HOME"] = home;
      saveConfig({ relay: "http://127.0.0.1:3000" });
      expect(existsSync(join(home, ".pi", "remote", "config.json"))).toBe(true);
      expect(loadConfig().relay).toBe("http://127.0.0.1:3000");
    } finally {
      if (prev === undefined) delete process.env["REMOTE_PI_HOME"];
      else process.env["REMOTE_PI_HOME"] = prev;
      rmSync(home, { recursive: true, force: true });
    }
  });
});
