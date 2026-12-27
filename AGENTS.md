# AGENTS.md

## Engineering Standards

- **Wire features end-to-end — no shortcuts or placeholders.** When implementing a feature across `pi-extension`, `relay`, and `app`, wire every layer required for the feature to actually work in the UI (host handler → protocol types → app model/repository → UI widget).
- **Never ship stub UI or silent fallbacks as "done".** Do not render placeholder values (like `—`) or route a command to a screen that lacks the requested data/behavior without explicitly completing the backing data flow first.
- **Verify what you built.** Run the relevant build/typecheck/analyze/test commands (`npm run build`, `npm test`, `flutter analyze`, `flutter build apk --debug`) and confirm the host daemon/process is restarted when changing `pi-extension`.
