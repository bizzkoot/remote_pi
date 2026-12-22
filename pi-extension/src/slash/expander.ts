import { readFileSync } from "node:fs";
import { dirname } from "node:path";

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
  | { kind: "action"; action: "session_compact" | "session_new"; commandName: string }
  | { kind: "expanded"; text: string; commandName: string; source: "skill" | "prompt" };

/**
 * Strip leading YAML frontmatter (`---\n...\n---\n`) from markdown files.
 */
export function stripFrontmatter(raw: string): string {
  const match = raw.match(/^---\r?\n[\s\S]*?\r?\n---\r?\n?/);
  return match ? raw.slice(match[0].length) : raw;
}

/**
 * Resolve an incoming app `user_message` starting with `/` into either:
 *  - a built-in session action (`/compact`, `/new`)
 *  - an expanded skill block (`/skill:<name> [args]`)
 *  - an expanded prompt template (`/<name> [args]`)
 *  - `{ kind: "none" }` (pass through unchanged to the agent)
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

  // Built-in session actions already supported natively by remote-pi.
  if (commandName === "compact" && !args) {
    return { kind: "action", action: "session_compact", commandName };
  }
  if (commandName === "new" && !args) {
    return { kind: "action", action: "session_new", commandName };
  }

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
