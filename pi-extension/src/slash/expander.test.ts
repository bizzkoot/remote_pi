import { describe, expect, test } from "vitest";
import { resolveSlashCommand, stripFrontmatter, type SlashCommandLike } from "./expander.js";

describe("stripFrontmatter", () => {
  test("removes leading YAML frontmatter", () => {
    const raw = "---\nname: demo\ndescription: test\n---\n\nHello world";
    expect(stripFrontmatter(raw)).toBe("\nHello world");
  });

  test("returns text unchanged without frontmatter", () => {
    expect(stripFrontmatter("Just markdown")).toBe("Just markdown");
  });
});

describe("resolveSlashCommand", () => {
  const sampleCommands: SlashCommandLike[] = [
    {
      name: "skill:demo",
      source: "skill",
      sourceInfo: { path: "/skills/demo/SKILL.md", baseDir: "/skills/demo" },
    },
    {
      name: "review",
      source: "prompt",
      sourceInfo: { path: "/prompts/review.md" },
    },
    {
      name: "remote-pi",
      source: "extension",
      sourceInfo: { path: "/ext/index.js" },
    },
  ];

  test("returns none for regular messages", () => {
    expect(resolveSlashCommand("hello world", () => sampleCommands)).toEqual({ kind: "none" });
  });

  test("maps /compact and /new to built-in actions", () => {
    expect(resolveSlashCommand("/compact")).toEqual({
      kind: "action",
      action: "session_compact",
      commandName: "compact",
    });
    expect(resolveSlashCommand("  /new  ")).toEqual({
      kind: "action",
      action: "session_new",
      commandName: "new",
    });
  });

  test("does not map /compact with extra args to action", () => {
    expect(resolveSlashCommand("/compact focus on tests", () => sampleCommands)).toEqual({
      kind: "none",
    });
  });

  test("expands /skill:<name> with args", () => {
    const res = resolveSlashCommand(
      "/skill:demo check auth",
      () => sampleCommands,
      () => "---\nname: demo\n---\nDo the demo steps.",
    );
    expect(res).toEqual({
      kind: "expanded",
      commandName: "skill:demo",
      source: "skill",
      text: '<skill name="demo" location="/skills/demo/SKILL.md">\nReferences are relative to /skills/demo.\n\nDo the demo steps.\n</skill>\n\ncheck auth',
    });
  });

  test("expands prompt template with $ARGUMENTS", () => {
    const res = resolveSlashCommand(
      "/review src/index.ts",
      () => sampleCommands,
      () => "Review the following file:\n$ARGUMENTS",
    );
    expect(res).toEqual({
      kind: "expanded",
      commandName: "review",
      source: "prompt",
      text: "Review the following file:\nsrc/index.ts",
    });
  });

  test("fails safe when file read throws", () => {
    const res = resolveSlashCommand(
      "/skill:demo",
      () => sampleCommands,
      () => {
        throw new Error("ENOENT");
      },
    );
    expect(res).toEqual({ kind: "none" });
  });

  test("leaves unknown or extension commands as none", () => {
    expect(resolveSlashCommand("/remote-pi status", () => sampleCommands)).toEqual({
      kind: "none",
    });
    expect(resolveSlashCommand("/nonexistent", () => sampleCommands)).toEqual({
      kind: "none",
    });
  });
});
