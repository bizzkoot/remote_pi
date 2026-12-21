import { mkdtempSync, mkdirSync, rmSync, symlinkSync, writeFileSync, realpathSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import {
  assertAllowedPath,
  canonicalizeRoot,
  listSubdirectories,
} from "./allowlist.js";

describe("folders/allowlist", () => {
  let tmpBase: string;
  let rootA: string;
  let rootSibling: string;

  beforeEach(() => {
    tmpBase = realpathSync(mkdtempSync(join(tmpdir(), "remote-pi-allowlist-")));
    rootA = join(tmpBase, "projects");
    rootSibling = join(tmpBase, "projects-secret");
    mkdirSync(rootA, { recursive: true });
    mkdirSync(rootSibling, { recursive: true });
  });

  afterEach(() => {
    rmSync(tmpBase, { recursive: true, force: true });
  });

  describe("canonicalizeRoot", () => {
    it("resolves an existing directory", () => {
      expect(canonicalizeRoot(rootA)).toBe(rootA);
    });

    it("resolves symlinks to canonical path", () => {
      const link = join(tmpBase, "projects-link");
      symlinkSync(rootA, link);
      expect(canonicalizeRoot(link)).toBe(rootA);
    });

    it("rejects empty path", () => {
      expect(() => canonicalizeRoot("")).toThrow(/required/i);
      expect(() => canonicalizeRoot("   ")).toThrow(/required/i);
    });

    it("rejects non-existent path", () => {
      expect(() => canonicalizeRoot(join(tmpBase, "does-not-exist"))).toThrow();
    });

    it("rejects regular files", () => {
      const file = join(rootA, "file.txt");
      writeFileSync(file, "hello");
      expect(() => canonicalizeRoot(file)).toThrow(/not a directory/i);
    });
  });

  describe("assertAllowedPath", () => {
    it("fails closed when allowedRoots is empty", () => {
      expect(() => assertAllowedPath(rootA, [])).toThrow(/No allowed roots/i);
    });

    it("allows the root itself and nested subdirectories", () => {
      const nested = join(rootA, "app", "src");
      mkdirSync(nested, { recursive: true });
      expect(assertAllowedPath(rootA, [rootA])).toBe(rootA);
      expect(assertAllowedPath(nested, [rootA])).toBe(nested);
    });

    it("prevents prefix attacks (/projects vs /projects-secret)", () => {
      expect(() => assertAllowedPath(rootSibling, [rootA])).toThrow(/outside allowed roots/i);
    });

    it("prevents directory traversal (..)", () => {
      const escaped = join(rootA, "..", "projects-secret");
      expect(() => assertAllowedPath(escaped, [rootA])).toThrow(/outside allowed roots/i);
    });

    it("rejects symlink escaping outside allowed root", () => {
      const link = join(rootA, "escape-link");
      symlinkSync(rootSibling, link);
      expect(() => assertAllowedPath(link, [rootA])).toThrow(/outside allowed roots/i);
    });

    it("rejects regular files inside allowed root", () => {
      const file = join(rootA, "readme.md");
      writeFileSync(file, "# hi");
      expect(() => assertAllowedPath(file, [rootA])).toThrow(/not a directory/i);
    });
  });

  describe("listSubdirectories", () => {
    it("returns allowed roots when targetPath is omitted or empty", () => {
      expect(listSubdirectories(undefined, [rootA])).toEqual({
        path: null,
        entries: [{ name: "projects", path: rootA }],
      });
      expect(listSubdirectories("", [rootA])).toEqual({
        path: null,
        entries: [{ name: "projects", path: rootA }],
      });
    });

    it("lists only immediate non-hidden, non-node_modules subdirectories sorted alphabetically", () => {
      mkdirSync(join(rootA, "zebra"));
      mkdirSync(join(rootA, "alpha"));
      mkdirSync(join(rootA, ".hidden"));
      mkdirSync(join(rootA, "node_modules"));
      mkdirSync(join(rootA, "alpha", "deep"));
      writeFileSync(join(rootA, "notes.txt"), "hello");

      expect(listSubdirectories(rootA, [rootA])).toEqual({
        path: rootA,
        entries: [
          { name: "alpha", path: join(rootA, "alpha") },
          { name: "zebra", path: join(rootA, "zebra") },
        ],
      });
    });

    it("throws when targetPath is outside allowedRoots", () => {
      expect(() => listSubdirectories(rootSibling, [rootA])).toThrow(/outside allowed roots/i);
    });

    it("throws when allowedRoots is empty and targetPath is provided", () => {
      expect(() => listSubdirectories(rootA, [])).toThrow(/No allowed roots/i);
    });
  });
});
