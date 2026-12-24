/**
 * Pi's built-in slash commands, and how each one is reachable from the phone.
 *
 * These live in Pi's TUI (`modes/interactive/interactive-mode.js`), NOT in the
 * SDK: `pi.getCommands()` returns only extension commands, prompt templates and
 * skills. So the app cannot enumerate or invoke them natively — this table is
 * the mapping, and it is the only place that knows about them.
 *
 * Routes:
 *  - `ctx`      handled in-process through the extension ctx (compact/new/reload)
 *  - `rpc`      forwarded to the daemon child's Pi RPC surface (see
 *               `@earendil-works/pi-coding-agent/dist/modes/rpc/rpc-types.d.ts`)
 *  - `app`      the phone has a native UI for it (picker / dialog / clipboard)
 *  - `terminal` TUI-only; the app answers with an explicit notice instead of
 *               leaking the literal `/name` into the prompt
 *
 * Keep in sync with `core/slash-commands.js` in the SDK (23 commands at
 * 0.79.10). pi-bolt-only commands (`/mcp`, `/bug`, `/llama`) are not listed —
 * an unknown command falls through to Pi's own prompt path, same as the TUI.
 */
export type SlashRoute = "ctx" | "rpc" | "app" | "terminal";

export interface SlashBuiltin {
  name: string;
  description: string;
  route: SlashRoute;
  /** Argument hint shown in the app picker, e.g. "[instructions]". */
  args?: string;
  /** True when the bare command cannot run without arguments. */
  requiresArgs?: boolean;
  /** App-side surface for `route: "app"` (drives which picker opens). */
  picker?: "model" | "thinking" | "name" | "fork" | "resume" | "copy" | "settings";
  /** Overrides the "terminal only" notice (e.g. when the app has an equivalent
   *  under a different name, like Close session for `/quit`). */
  hint?: string;
}

export const SLASH_BUILTINS: readonly SlashBuiltin[] = [
  {
    name: "compact",
    description: "Compact the current context",
    route: "ctx",
    args: "[instructions]",
  },
  { name: "new", description: "Start a new session", route: "ctx" },
  { name: "reload", description: "Reload extensions, skills, prompts and themes", route: "ctx" },
  { name: "model", description: "Select a model", route: "app", args: "[provider/model]", picker: "model" },
  { name: "thinking", description: "Set the thinking level", route: "app", args: "[level]", picker: "thinking" },
  {
    name: "name",
    description: "Set the session display name",
    route: "rpc",
    args: "[name]",
  },
  { name: "session", description: "Show session info and stats", route: "rpc" },
  {
    name: "clone",
    description: "Duplicate the session at its current position",
    route: "rpc",
  },
  {
    name: "fork",
    description: "Create a new session from an earlier message",
    route: "rpc",
    args: "[entry-id]",
    requiresArgs: true,
  },
  {
    name: "resume",
    description: "Switch to another session",
    route: "rpc",
    args: "<session-path>",
    requiresArgs: true,
  },
  {
    name: "export",
    description: "Export the session as HTML",
    route: "rpc",
    args: "[path]",
  },
  { name: "copy", description: "Copy the last reply", route: "app", picker: "copy" },
  { name: "settings", description: "Open settings", route: "app", picker: "settings" },
  // TUI-only: no SDK/RPC surface, or meaningless without a terminal.
  { name: "tree", description: "Navigate the session tree", route: "terminal" },
  { name: "scoped-models", description: "Configure Ctrl+P model cycling", route: "terminal" },
  { name: "import", description: "Import a JSONL session", route: "terminal" },
  { name: "share", description: "Share the session as a gist", route: "terminal" },
  { name: "trust", description: "Save a project trust decision", route: "terminal" },
  { name: "login", description: "Configure provider authentication", route: "terminal" },
  { name: "logout", description: "Remove provider authentication", route: "terminal" },
  { name: "hotkeys", description: "Show keyboard shortcuts", route: "terminal" },
  { name: "changelog", description: "Show changelog entries", route: "terminal" },
  { name: "quit", description: "Close this session", route: "terminal", hint: "Use Close session (long-press the session on Home)." },
];

export function findBuiltin(name: string): SlashBuiltin | undefined {
  return SLASH_BUILTINS.find((b) => b.name === name);
}
