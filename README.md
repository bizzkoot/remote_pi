<p align="center">
  <img src="branding/logo-full.svg" width="140" alt="Remote Pi logo" />
</p>

<h1 align="center">Remote Pi (Fork)</h1>

<p align="center">
  Control your <a href="https://github.com/earendil-works/pi">Pi coding agent</a> from your phone.
  Pair with a one-time QR code, chat with your local agent, browse allowed folders, run slash commands, and download files directly to your device.
</p>

> **No prebuilt APKs are released here.**
> If you want to use the Android app, build the APK yourself using the steps below.

---

## About This Fork

This repository is a customized fork of Remote Pi focused on **self-built mobile control** and **extra host-to-phone workflows**.

Compared to the base project, this fork does **not** point users to prebuilt store apps, published npm packages, or hosted relay servers. Instead, you install the extension directly from this repository, build the Android APK yourself, and run your own relay (see [`relay/README.md`](./relay/README.md)).

### What's New in This Fork

- **Browse folders & start sessions remotely**
  - Choose which host directories the phone is allowed to see using `/remote-pi allow-root <path>`.
  - Manage the allowlist anytime with `/remote-pi allow-root list` and `/remote-pi allow-root remove <path>`.
  - Use **Open folder** on the app's Home screen to browse subfolders and launch a new Pi daemon session directly in that folder *(requires the background supervisor — see [Enable Remote Folder Sessions](#optional-enable-remote-folder-sessions))*.
- **Slash commands from your phone**
  - Tap the **`/`** button in the chat input bar (or type a slash command) to open a searchable list of all Pi commands — built-ins, extensions, prompts, and skills.
  - Supports actions like `/compact` and `/new`, expands skills/prompts, and runs extension commands directly from mobile.
- **Download local files from your computer to your phone**
  - Tap `file://` or absolute file path links in agent replies to download files from the session's working directory straight to your phone's **Downloads** folder.
  - Downloads are sandboxed to the working directory, show progress with cancel/open controls, resume from partial downloads, and verify integrity with SHA-256.
  - All download UI text is in English.
- **Close daemon sessions from the app**
  - Long-press a session on the Home screen and tap **Close session** (with a confirmation dialog) to cleanly stop and unregister it.

### Fixes & Improvements

- **Mid-turn streaming**: Assistant text now streams properly even if your phone connects in the middle of a turn that started in the terminal.
- **Cleaner Pi startup**: Host-provided Pi packages (`@earendil-works/pi-coding-agent`, `@earendil-works/pi-tui`, and `typebox`) are declared as `peerDependencies` to avoid duplicate module warnings.
- **Custom relay URL input**: Fixed the onboarding relay URL text field resetting while typing or during screen rebuilds.
- **Reliable Android file opening**: Downloaded files (including APKs) now open reliably using proper URI permissions, and open errors are displayed clearly in the download banner.

---

## Install the Pi Extension (from this fork)

### Prerequisites

- Node.js `>= 20`
- [pnpm](https://pnpm.io/)
- Pi coding agent installed

### Steps

1. Clone this repository:

   ```bash
   git clone https://github.com/bizzkoot/remote_pi.git
   cd remote_pi
   ```

2. Build the extension:

   ```bash
   cd pi-extension
   pnpm install
   pnpm build
   ```

3. Install it into Pi from your local clone:

   ```bash
   pi install /path/to/remote_pi/pi-extension
   ```

   *(Replace `/path/to/remote_pi` with the actual path where you cloned the repo.)*

4. Start Pi in your project and run:

   ```
   /remote-pi
   ```

   Follow the setup wizard to set your agent name, session name, and relay URL, then scan the printed QR code with the mobile app.

### Optional: Enable Remote Folder Sessions

To **start** or **close** sessions from your phone (not just browse folders), you need two quick commands inside Pi:

1. Start the background supervisor (`pi-supervisord`):

   ```
   /remote-pi install
   ```

   > **Don't confuse the two install commands:**
   > - `pi install <path>` (in your terminal) installs the **Pi extension** itself.
   > - `/remote-pi install` (inside Pi chat) installs the **`pi-supervisord` background service** (`launchd` on macOS, `systemd` on Linux, Task Scheduler on Windows — prompts for **admin** rights on Windows) and links the `remote-pi` / `pi-supervisord` CLI commands. You can also run `pi-supervisord` manually instead.

2. Allow the folders your phone is permitted to browse:

   ```
   /remote-pi allow-root /path/to/your/projects
   ```

You can also run:

- `/remote-pi allow-root list` — view allowed root folders
- `/remote-pi allow-root remove /path/to/your/projects` — remove a folder
- `/remote-pi uninstall` — remove the `pi-supervisord` background service later (keeps your registry)

---

## Build the Android APK Yourself

Prebuilt APKs are **not** published in this repository. Build it locally whenever you need it.

### Prerequisites

- [Flutter SDK](https://docs.flutter.dev/get-started/install) (Dart SDK `>= 3.11.5`)
- Android Studio / Android SDK + JDK 17
- Android device running **Android 14 (API 34) or higher** (`minSdk = 34`)

### Steps

1. Go to the Flutter app directory:

   ```bash
   cd app
   ```

2. Fetch dependencies:

   ```bash
   flutter pub get
   ```

3. Build the release APK:

   ```bash
   flutter build apk --release
   ```

   The built APK will be saved to:

   ```
   app/build/app/outputs/flutter-apk/app-release.apk
   ```

   > **Signing note:** If `app/android/key.properties` is not present, release builds automatically fall back to the debug signing key so you can build and install locally without extra setup.

4. Install the APK on your phone:

   - Copy `app-release.apk` to your phone and open it, **or**
   - Install via USB with ADB:

     ```bash
     adb install app/build/app/outputs/flutter-apk/app-release.apk
     ```

---

## Relay (Self-Hosted)

Remote Pi routes messages between the mobile app and the Pi extension over WebSocket via a relay server.

Because the relay operator can see message contents in transit and controls routing, **run your own relay** — especially for private or sensitive work. Full setup instructions and security details live in **[`relay/README.md`](./relay/README.md)**.

---

## What's in this repo

| Package | Stack | Role |
|---|---|---|
| [`app/`](./app) | Flutter (Android / iOS) | Mobile client |
| [`pi-extension/`](./pi-extension) | Node + TypeScript | Pi extension exposing `/remote-pi` |
| [`relay/`](./relay) | Rust + Tokio | WebSocket routing + signed mesh membership storage |
| [`site/`](./site) | NextJS | Landing page + legal pages |

## Architecture

```
Flutter app ──wss──► Relay (Rust) ◄──wss── Pi extension (Node)
                                                  │
                                           Local Pi process
                                                  │
                                           UDS broker (local mesh)
                                                  │
                                           Other agents on the same machine
```

- **Pairing** via short-lived QR code; peers persisted in Keychain (mobile) and `~/.pi/remote/` (desktop)
- **Ed25519 authentication** — the Relay handshake proves possession of the connection key; App↔Pi pairing is enforced by the endpoints. For Pi↔Pi routing, the current Relay permits a route when a correctly signed Owner blob lists both Pi keys; that check does not prove the Owner paired with or controls either Pi
- **TLS protects traffic in transit**, but current payloads are not E2E; see [`relay/README.md`](./relay/README.md) for the exact trust boundary

## Local agent mesh

When multiple Pi agents run on the same machine, they discover each other through a **Unix Domain Socket broker** managed by the extension. One agent wins the leader election and binds the socket; the others connect as clients. For targets on that same machine, agents use the opaque addresses returned by `list_peers` — no relay, no network, no extra config.

Three LLM-facing tools are exposed in the Pi chat:

- `list_peers` — lists local and cross-PC addresses available to the agent
- `agent_send` — sends a unicast message and waits for a delivery ACK. Compatible ACK values are `received`, `busy`, `denied`, and `timeout`; current brokers return `received`, `denied`, or `timeout`, while `busy` only indicates a dropped message from an old broker leader that must be restarted before resending. Broadcast is `sent` with no ACK. Asynchronous content replies use `re`
- `agent_request` — request/response with timeout, available only as deprecated legacy behavior

This lets you set up local multi-agent workflows (e.g. a `backend` agent asks a `frontend` agent for help) entirely on your machine, in parallel with the remote mobile pairing.

### Optional companion: `@eko24ive/pi-ask`

```bash
pi install npm:@eko24ive/pi-ask
```

With pi-ask installed, the agent's `ask_user` clarification prompts (structured questions with options, multi-select, and previews) render natively in the mobile app — answer from your phone and the flow resolves on the desktop. Without it, the agent asks in plain chat text (still answerable from the phone). Remote Pi works either way.

## Status

The fork is actively used and functional. Planning notes and roadmap live in [`plan/`](./plan).

## License

License is per-package — see each subproject's `LICENSE` file (the `pi-extension` is MIT). A repository-wide license decision is pending.
