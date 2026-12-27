import { mkdirSync, mkdtempSync, rmSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, test } from "vitest";
import { prunePiFiles, startFilesPruner } from "./prune.js";

describe("prunePiFiles", () => {
  test("deletes old regular files, keeps fresh ones and skips missing dir", () => {
    const root = mkdtempSync(join(tmpdir(), "rp-prune-"));
    try {
      expect(prunePiFiles(root)).toBe(0); // no .pi/files → no-op

      const dir = join(root, ".pi", "files");
      mkdirSync(dir, { recursive: true });
      const old = join(dir, "old.apk");
      const fresh = join(dir, "fresh.apk");
      writeFileSync(old, "x");
      writeFileSync(fresh, "y");
      mkdirSync(join(dir, "nested"));
      const now = Date.now();
      const twoHoursAgo = new Date(now - 2 * 60 * 60 * 1000);
      utimesSync(old, twoHoursAgo, twoHoursAgo);

      expect(prunePiFiles(root, 60 * 60 * 1000, now)).toBe(1);
      expect(prunePiFiles(root, 60 * 60 * 1000, now)).toBe(0);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("startFilesPruner prunes immediately and returns a stop function", () => {
    const root = mkdtempSync(join(tmpdir(), "rp-prune-"));
    try {
      const dir = join(root, ".pi", "files");
      mkdirSync(dir, { recursive: true });
      const old = join(dir, "old.apk");
      writeFileSync(old, "x");
      const twoHoursAgo = new Date(Date.now() - 2 * 60 * 60 * 1000);
      utimesSync(old, twoHoursAgo, twoHoursAgo);

      const stop = startFilesPruner(root, 60 * 60 * 1000, 60 * 60 * 1000);
      expect(prunePiFiles(root, 60 * 60 * 1000)).toBe(0);
      stop();
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });
});
