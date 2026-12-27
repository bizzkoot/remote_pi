import { readFileSync } from "node:fs";
import { dirname } from "node:path";
import { findBuiltin, type SlashBuiltin } from "./builtins.js";

/** Minimal subset of `@earendil-works/pi-coding-agent`'s `SlashCommandInfo`. */
export interface SlashCommandLike {
  name: string;
  description?: string;
  source: "extension" | "prompt" | "skill";
  sourceInfo: {
    path?: string;
    baseDir?: string;
  };
}

export type SlashResolution =
  | { kind: "none" }
  | {
      kind: "action";
      action: "session_compact" | "session_new" | "session_reload";
      commandName: string;
      /** `/compact <instructions>` — forwarded to the SDK compaction prompt. */
      customInstructions?: string;
    }
  | { kind: "model_set"; provider: string; modelId: string; commandName: string }
  | { kind: "thinking_set"; level: string; commandName: string }
  | {
      kind: "rpc";
      command: Record<string, unknown>;
      commandName: string;
      /** The command replaces the active session (fork/clone/resume/import). */
      replacesSession?: boolean;
      /** Rendered as a notice in the app when the RPC returns. */
      summarize?: (response: unknown) => string;
    }
  | {
      kind: "app";
      commandName: string;
      picker: NonNullable<SlashBuiltin["picker"]>;
      message: string;
    }
  | { kind: "terminal"; commandName: string; message: string }
  | { kind: "expanded"; text: string; commandName: string; source: "skill" | "prompt" };

/**
 * Strip leading YAML frontmatter (`---\n...\n---\n`) from markdown files.
 */
export function stripFrontmatter(raw: string): string {
  const match = raw.match(/^---\r?\n[\s\S]*?\r?\n---\r?\n?/);
  return match ? raw.slice(match[0].length) : raw;
}

/** Maps one built-in command + its args onto a concrete route. */
function routeBuiltin(
  builtin: SlashBuiltin,
  commandName: string,
  args: string,
): SlashResolution {
  const terminalNotice = (): SlashResolution => ({
    kind: "terminal",
    commandName,
    message:
      builtin.hint ??
      `/${commandName} is only available in the Pi terminal on your Mac.`,
  });

  switch (builtin.name) {
    case "compact":
      return {
        kind: "action",
        action: "session_compact",
        commandName,
        ...(args ? { customInstructions: args } : {}),
      };
    case "new":
      return { kind: "action", action: "session_new", commandName };
    case "reload":
      return { kind: "action", action: "session_reload", commandName };
    case "model": {
      if (!args) {
        return {
          kind: "app",
          commandName,
          picker: "model",
          message: "Pick a model",
        };
      }
      // `/model provider/id` → the same action the picker sheet sends.
      const slash = args.lastIndexOf("/");
      if (slash <= 0) {
        return {
          kind: "terminal",
          commandName,
          message: "Use /model <provider>/<model>, or pick from the app.",
        };
      }
      return {
        kind: "model_set",
        commandName,
        provider: args.slice(0, slash),
        modelId: args.slice(slash + 1),
      };
    }
    case "thinking": {
      if (!args) {
        return {
          kind: "app",
          commandName,
          picker: "thinking",
          message: "Pick a thinking level",
        };
      }
      if (!/^(off|minimal|low|medium|high|xhigh)$/.test(args)) {
        return {
          kind: "terminal",
          commandName,
          message:
            "Usage: /thinking off|minimal|low|medium|high|xhigh, or pick from the app.",
        };
      }
      return { kind: "thinking_set", commandName, level: args };
    }
    case "name": {
      // No args → show the current name (same as the TUI).
      if (!args) {
        return {
          kind: "rpc",
          commandName,
          command: { type: "get_state" },
          summarize: (r) => {
            const name = (r as { data?: { sessionName?: unknown } })?.data?.sessionName;
            return typeof name === "string" && name
              ? `Session name: ${name}`
              : "This session has no name yet. Use /name <name>.";
          },
        };
      }
      return {
        kind: "rpc",
        commandName,
        command: { type: "set_session_name", name: args },
        summarize: () => `Session named \"${args}\"`,
      };
    }
    case "session":
      return {
        kind: "rpc",
        commandName,
        command: { type: "get_session_stats" },
        summarize: (r) => formatStats(r),
      };
    case "clone":
      return {
        kind: "rpc",
        commandName,
        command: { type: "clone" },
        replacesSession: true,
        summarize: () => "Session cloned",
      };
    case "fork": {
      if (!args) {
        // The phone-side message picker isn't built yet: point at the entry id
        // instead of pretending to offer a list.
        return {
          kind: "app",
          commandName,
          picker: "fork",
          message:
            "Use /fork <entry-id> (ids come from the Mac terminal) — the phone picker isn't available yet.",
        };
      }
      return {
        kind: "rpc",
        commandName,
        command: { type: "fork", entryId: args },
        replacesSession: true,
        summarize: () => "Forked into a new session",
      };
    }
    case "resume": {
      if (!args) {
        return {
          kind: "app",
          commandName,
          picker: "resume",
          message:
            "Use /resume <session-path> — the phone session picker isn't available yet.",
        };
      }
      return {
        kind: "rpc",
        commandName,
        command: { type: "switch_session", sessionPath: args },
        replacesSession: true,
        summarize: () => "Switched session",
      };
    }
    case "export": {
      return {
        kind: "rpc",
        commandName,
        command: { type: "export_html", ...(args ? { outputPath: args } : {}) },
        summarize: (r) => {
          const path = (r as { data?: { path?: unknown } })?.data?.path;
          return typeof path === "string"
            ? `Session exported to ${path}`
            : "Session exported";
        },
      };
    }
    case "copy":
    case "settings":
    case "quit":
      return {
        kind: "app",
        commandName,
        picker: builtin.picker ?? "settings",
        message:
          builtin.name === "quit"
            ? "Close this session from the Home screen (long-press the session)."
            : builtin.description,
      };
    default:
      return terminalNotice();
  }
}

/** Compact one-line rendering of `get_session_stats` for an app notice. */
function formatStats(response: unknown): string {
  const data = (response as { data?: Record<string, unknown> } | null)?.data;
  if (!data || typeof data !== "object") return "No session stats available.";
  const tokens = (data["tokens"] ?? {}) as Record<string, unknown>;
  const parts: string[] = [];
  const num = (label: string, value: unknown) => {
    if (typeof value === "number" && Number.isFinite(value)) {
      parts.push(`${label}: ${value}`);
    }
  };
  num("messages", data["totalMessages"]);
  num("tool calls", data["toolCalls"]);
  num("tokens", tokens["total"]);
  num("cost", data["cost"]);
  if (typeof data["sessionFile"] === "string" && data["sessionFile"]) {
    parts.push(`file: ${data["sessionFile"]}`);
  }
  return parts.length > 0 ? parts.join(" · ") : "No session stats available.";
}

/**
 * Resolve an incoming app message starting with `/` into a concrete route:
 *  - built-in session actions (`/compact [instructions]`, `/new`, `/reload`)
 *  - typed model/thinking actions (`/model <p/m>`, `/thinking <level>`)
 *  - Pi RPC builtins (`/name`, `/session`, `/clone`, `/fork`, `/resume`, `/export`)
 *  - app-native pickers (`/model`, `/thinking`, `/name`, `/copy`, `/settings`)
 *  - explicit notices for TUI-only commands (never leaked into the prompt)
 *  - an expanded skill block (`/skill:<name> [args]`) or prompt template
 *  - `{ kind: "none" }` — send as-is; Pi's own prompt path handles extension
 *    commands and plain text, exactly like the terminal does
 *
 * Fails safe: any lookup or file-read error returns `{ kind: "none" }`.
 */
export function resolveSlashCommand(
  text: string,
  getCommands?: () => SlashCommandLike[],
  readFile: (path: string) => string = (p) => readFileSync(p, "utf-8"),
): SlashResolution {
  const trimmed = text.trimStart();
  if (!trimmed.startsWith("/")) return { kind: "none" };

  const spaceIdx = trimmed.indexOf(" ");
  const commandName = spaceIdx === -1 ? trimmed.slice(1) : trimmed.slice(1, spaceIdx);
  const args = spaceIdx === -1 ? "" : trimmed.slice(spaceIdx + 1).trim();

  if (!commandName) return { kind: "none" };

  const builtin = findBuiltin(commandName);
  if (builtin) return routeBuiltin(builtin, commandName, args);

  if (!getCommands) return { kind: "none" };

  let commands: SlashCommandLike[];
  try {
    commands = getCommands();
  } catch {
    return { kind: "none" };
  }

  // Skill commands: /skill:<name> [args]
  if (commandName.startsWith("skill:")) {
    const skillName = commandName.slice("skill:".length);
    const cmd = commands.find(
      (c) => c.source === "skill" && (c.name === commandName || c.name === skillName),
    );
    const filePath = cmd?.sourceInfo?.path;
    if (!cmd || !filePath) return { kind: "none" };
    try {
      const body = stripFrontmatter(readFile(filePath)).trim();
      const baseDir = cmd.sourceInfo.baseDir ?? dirname(filePath);
      const block = `<skill name="${skillName}" location="${filePath}">\nReferences are relative to ${baseDir}.\n\n${body}\n</skill>`;
      return {
        kind: "expanded",
        text: args ? `${block}\n\n${args}` : block,
        commandName,
        source: "skill",
      };
    } catch {
      return { kind: "none" };
    }
  }

  // Prompt templates: /<name> [args]
  const promptCmd = commands.find((c) => c.source === "prompt" && c.name === commandName);
  const promptPath = promptCmd?.sourceInfo?.path;
  if (promptCmd && promptPath) {
    try {
      const body = stripFrontmatter(readFile(promptPath)).trim();
      let expanded: string;
      if (body.includes("$ARGUMENTS") || body.includes("$@")) {
        expanded = body.replaceAll("$ARGUMENTS", args).replaceAll("$@", args);
      } else {
        expanded = args ? `${body}\n\n${args}` : body;
      }
      return {
        kind: "expanded",
        text: expanded,
        commandName,
        source: "prompt",
      };
    } catch {
      return { kind: "none" };
    }
  }

  return { kind: "none" };
}
