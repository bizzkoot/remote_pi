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

  test("maps /compact with instructions to the action (TUI parity)", () => {
    expect(resolveSlashCommand("/compact focus on tests", () => sampleCommands)).toEqual({
      kind: "action",
      action: "session_compact",
      commandName: "compact",
      customInstructions: "focus on tests",
    });
  });

  test("maps /model with an argument to model_set, without one to the app picker", () => {
    expect(resolveSlashCommand("/model anthropic/claude-opus-4-7")).toEqual({
      kind: "model_set",
      commandName: "model",
      provider: "anthropic",
      modelId: "claude-opus-4-7",
    });
    expect(resolveSlashCommand("/model")).toMatchObject({
      kind: "app",
      picker: "model",
    });
  });

  test("maps /thinking to thinking_set only for a valid level", () => {
    expect(resolveSlashCommand("/thinking high")).toEqual({
      kind: "thinking_set",
      commandName: "thinking",
      level: "high",
    });
    expect(resolveSlashCommand("/thinking")).toMatchObject({ kind: "app", picker: "thinking" });
    expect(resolveSlashCommand("/thinking banana")).toMatchObject({
      kind: "terminal",
      commandName: "thinking",
    });
  });

  test("routes RPC-backed builtins with their Pi RPC command", () => {
    expect(resolveSlashCommand("/name demo")).toMatchObject({
      kind: "rpc",
      command: { type: "set_session_name", name: "demo" },
    });
    expect(resolveSlashCommand("/session")).toMatchObject({
      kind: "rpc",
      command: { type: "get_session_stats" },
    });
    expect(resolveSlashCommand("/clone")).toMatchObject({
      kind: "rpc",
      command: { type: "clone" },
      replacesSession: true,
    });
    expect(resolveSlashCommand("/fork abc123")).toMatchObject({
      kind: "rpc",
      command: { type: "fork", entryId: "abc123" },
    });
    expect(resolveSlashCommand("/resume /tmp/s.jsonl")).toMatchObject({
      kind: "rpc",
      command: { type: "switch_session", sessionPath: "/tmp/s.jsonl" },
    });
  });

  test("never leaks a TUI-only builtin into the prompt", () => {
    for (const text of ["/tree", "/share", "/login", "/scoped-models", "/import x"]) {
      const res = resolveSlashCommand(text);
      expect(res.kind).toBe("terminal");
      if (res.kind === "terminal") expect(res.message).toMatch(/terminal|Close session/i);
    }
  });

  test("routes /reload to the ctx action and /copy to the app", () => {
    expect(resolveSlashCommand("/reload")).toEqual({
      kind: "action",
      action: "session_reload",
      commandName: "reload",
    });
    expect(resolveSlashCommand("/copy")).toMatchObject({ kind: "app", picker: "copy" });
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
