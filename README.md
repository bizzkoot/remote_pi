<p align="center">
  <img src="branding/logo-full.svg" width="140" alt="Remote Pi logo" />
</p>

<h1 align="center">Remote Pi (Fork)</h1>

<p align="center">
  Control your <a href="https://github.com/earendil-works/pi">Pi coding agent</a> from your phone.
  Pair with a one-time QR code, manage multi-daemon project sessions, run slash commands with native mobile pickers, and download files directly to your device.
</p>

> **No prebuilt APKs are released here.**
> If you want to use the Android app, build the `arm64-v8a` release APK yourself using the steps below.

---

## About This Fork

This repository is a customized fork of [`jacobaraujo7/remote_pi`](https://github.com/jacobaraujo7/remote_pi) focused on **self-built mobile control**, **multi-session project management**, and **richer host-to-phone workflows**.

Compared to upstream, this fork does **not** point users to prebuilt store apps, published npm packages, or hosted relay servers. Instead, you install the extension directly from this repository, build the Android APK yourself, and run your own relay (see [`relay/README.md`](./relay/README.md)).

### Maintained scope: 3 packages only

This fork is maintained for **three components**, and only these three:

| Component | What we maintain |
|---|---|
| [`app/`](./app) | Android mobile client (self-built `arm64-v8a` APK) |
| [`pi-extension/`](./pi-extension) | The Pi extension (`/remote-pi`), including `pi-supervisord` |
| [`relay/`](./relay) | Self-hosted WebSocket relay |

Everything else in the tree is inherited from upstream and **is not maintained here**.

**Target platforms: macOS host + Android phone.** The host-side features are built and tested on macOS (launchd service, `/sbin/shutdown` power control, Tailscale interface detection) and the phone client is built as an **`arm64-v8a` Android APK**. Other hosts (Windows/Linux) and the iOS build come from upstream and are untested here — they may work, but nothing in this fork is verified against them.

### Do not use `cockpit/`

Upstream develops a separate Flutter **desktop** client in [`cockpit/`](./cockpit) (plus `cockpit-server`, its own Rust CLI, and Flutter packages). It is **not maintained by this fork and not recommended for use**: it expects upstream's protocol, while this fork has changed the protocol in `pi-extension/` and `relay/` to fit our own needs (e.g. `context_percent` in room metadata, fork-only slash routing, the supervisor control room, allow-root folder browsing, host power actions). Pointing a cockpit build at this fork's extension/relay is unsupported and will misbehave or simply not connect.

If you want cockpit, use upstream [`jacobaraujo7/remote_pi`](https://github.com/jacobaraujo7/remote_pi) — their `app/`, `pi-extension/` and `relay/` are untouched by our changes, and our fork's changes never touch `cockpit/`, so the two stay merge-clean in both directions.

### What's New in This Fork

- **Project cards & multi-daemon session management**
  - Choose which host directories the phone can browse with `/remote-pi allow-root <path>` (`list` / `remove` supported).
  - Use **Open folder** on the Home screen to browse subfolders and launch Pi daemon sessions directly in that folder *(requires `pi-supervisord` — see [Enable Remote Folder Sessions](#optional-enable-remote-folder-sessions))*.
  - Run **multiple daemon instances per folder**; the Home screen groups sessions under **project cards** with per-session filtering.
  - **Re-activate offline folder sessions** directly from the Home screen via the terminal icon.
  - **Stop** active daemon sessions (routed through the live `__supervisor__` control room) to keep the project visible in **All / Offline** with history intact, or **permanently delete** offline sessions (host unregister + history purge) with confirmation.
  - Home defaults to **All** with active projects sorted ahead of stopped/offline ones.
  - Newly launched daemon terminals start a **fresh** session, while crash/reboot restarts continue the existing session (`--continue`).
  - Manual terminal launches automatically reclaim slot `#1` from a registered daemon.
- **Slash commands & native mobile pickers**
  - Tap **`/`** in the chat input bar (or type a slash command) for a searchable list of Pi commands — built-ins, extensions, prompts, and skills.
  - **Native pickers** for thinking level, fork, settings, quit (routed to the close-session hint), and model selection with **model cost** display.
  - Host slash-command results are surfaced directly in the app, and terminal-only commands are clearly blocked instead of silently failing.
- **Live session info & mobile UX**
  - Session info shows live **provider**, **model**, **thinking level**, and **context-window usage %**.
  - **Quote & reply**: select any text in an agent reply and tap **Quote** in the selection toolbar to preview it above the composer and send it as a Markdown blockquote.
  - **One-tap copy buttons** on agent replies and compaction summaries.
  - **Swipe gestures**: swipe right in chat to go back (on phones) and swipe left/right on the Home screen to cycle **All / Online / Offline** filters.
  - **Send-on-Enter** toggle in Settings.
  - **JetBrains Mono** for monospace text with slightly thicker small text for readability.
- **Download local files from your computer to your phone**
  - Tap `file://` or absolute file path links in agent replies to download files from the session's working directory straight to your phone's **Downloads** folder.
  - Downloads are sandboxed to the working directory, show progress with cancel/open controls, resume from partial downloads, and verify integrity with SHA-256.
  - Host automatically prunes stale files in `.pi/files` every hour.
- **Host power control**
  - Optional **Shut down Mac** action in app settings, configured so macOS does not reopen apps after an app-triggered shutdown.
  - **One-time setup on the Mac** (the daemon has no GUI, so it cannot show an Automation prompt):

    ```bash
    echo "$USER ALL=(root) NOPASSWD: /sbin/shutdown" | sudo tee /etc/sudoers.d/remote-pi
    sudo chmod 440 /etc/sudoers.d/remote-pi
    ```

    Without this the app shows an `action_error` explaining the same command instead of silently doing nothing.
- **Off-LAN access over Tailscale**
  - Keep using your self-hosted relay from cellular (or any network) by adding the Mac's Tailscale URL as a **fallback relay** — no extra server on the Mac and no manual switching between Wi-Fi and mobile data. See [Connect from outside your home network](#connect-from-outside-your-home-network-tailscale).

### Fixes & Improvements

- **Connection & sync reliability**: Reconnect automatically on app resume, network-ordered relay candidate racing on failover, hardened reconnect path, and **pull-to-refresh** on the Home screen.
- **Resume & subagent stability**: Unsticks the resume path, recovers locally-offline rooms, and keeps subagent sessions out of the mesh.
- **Room & tab stability**: Keeps the Home tab selected and refreshes stale room names.
- **Mid-turn streaming & persistence**: Assistant text streams properly when connecting mid-turn, and streamed replies persist even when `turn_end` arrives before `agent_done`.
- **Cleaner Pi startup**: Host-provided Pi packages (`@earendil-works/pi-coding-agent`, `@earendil-works/pi-tui`, and `typebox`) are declared as `peerDependencies` to avoid duplicate module warnings.
- **Custom relay URL input**: Fixed the onboarding relay URL text field resetting while typing or during screen rebuilds.

---

## Install the Pi Extension (from this fork)

### New install: full order

1. Start the relay — the extension and app both need it. Build it from this fork, see [Relay (Self-Hosted)](#relay-self-hosted).
2. Install the Pi extension below and run `/remote-pi setup`.
3. Inside Pi, run `/remote-pi install` to set up `pi-supervisord` — required for folder sessions, multi-daemon, and **Close/Delete** from the phone.
4. `/remote-pi allow-root /path/to/your/projects` so the phone can browse folders.
5. (macOS, optional) add the sudoers line for **Shut down Mac** — see [Host power control](#whats-new-in-this-fork).
6. (Optional) Tailscale fallback relay — see [Connect from outside your home network](#connect-from-outside-your-home-network-tailscale).
7. Build and install the `arm64-v8a` APK, then pair with the QR code from `/remote-pi pair`.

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

To **start**, **re-activate**, or **close** sessions from your phone (not just browse folders), run these two commands inside Pi:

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

### Connect from outside your home network (Tailscale)

When your phone leaves the home Wi-Fi it can no longer reach a LAN-only relay. Point it at the same relay over **Tailscale** with a fallback URL — no second relay, no extra server on the Mac, and no manual switching.

**On the Mac**

1. Install Tailscale and log in; the relay already listens on `0.0.0.0:3000` (`relay/src/main.rs`), so nothing in the relay needs changing. Just keep the relay running.
2. Keep `pi-supervisord` running (see [Enable Remote Folder Sessions](#optional-enable-remote-folder-sessions)) — the app asks it for the Mac's Tailscale address.

**On the phone**

3. Install the Tailscale app, log in to the same tailnet, and turn it on.
4. Open **Settings → Relay**:
   - **Primary**: your relay's LAN URL, e.g. `http://192.168.1.140:3000`
   - **Fallback**: tap **Detect from Mac** — the app asks `pi-supervisord` for the Mac's Tailscale URL (`http://100.x.y.z:3000`, same port as the primary) and fills it in. You can also type it (or the MagicDNS name, e.g. `http://<mac>.<tailnet>.ts.net:3000`) manually.
   - Tap **Save**.

**How it behaves**

- On every connect the app tries the **primary first** (short 4s timeout), then the **fallback** (10s), and remembers which one answered.
- The fallback is only a different transport path to the **same relay, same peer and same rooms** — you see the exact same session folders, chats and history over Wi-Fi or over Tailscale, and you never edit the URL when moving between them.
- A pairing QR generated on the Mac now also carries `fb=<tailscale url>`, so scanning a fresh QR auto-fills the fallback.
- Pin it in `~/.pi/remote/config.json` with `"fallback_relay": "http://100.x.y.z:3000"` if you prefer not to rely on interface detection.
- Off-LAN, `http://` over Tailscale is already encrypted on the wire (WireGuard) — `tailscale serve`/HTTPS is optional, not required.

## Build the Android APK Yourself

Prebuilt APKs are **not** published in this repository. Build an `arm64-v8a` release APK locally whenever you need it.

### Prerequisites

- [Flutter SDK](https://docs.flutter.dev/get-started/install) (Dart SDK `>= 3.11.5`)
- Android Studio / Android SDK + JDK 17 *(or Docker)*
- Android device running **Android 14 (API 34) or higher** (`minSdk = 34`)

### Option A: Local Flutter build

1. Go to the Flutter app directory and fetch dependencies:

   ```bash
   cd app
   flutter pub get
   ```

2. Build the `arm64-v8a` release APK:

   ```bash
   flutter build apk --release --target-platform android-arm64
   ```

   The built APK will be saved to:

   ```
   app/build/app/outputs/flutter-apk/app-release.apk
   ```

   > **Signing note:** If `app/android/key.properties` is not present, release builds automatically fall back to the debug keystore so they install in-place over existing debug builds via `adb install -r` without wiping app data.

3. Install the APK on your phone:

   - Copy `app-release.apk` to your phone and open it, **or**
   - Install via USB with ADB:

     ```bash
     adb install -r app/build/app/outputs/flutter-apk/app-release.apk
     ```

### Option B: Docker build

From the repository root:

```bash
./scripts/docker-build-apk.sh release-arm64
```

*(Also supports `debug` and universal `release` modes.)*

---

## Relay (Self-Hosted)

Remote Pi routes messages between the mobile app and the Pi extension over WebSocket via a relay server.

Because the relay operator can see message contents in transit and controls routing, **run your own relay** — especially for private or sensitive work. Full setup instructions and security details live in **[`relay/README.md`](./relay/README.md)**.

> **Build the relay from this fork, not the upstream image.**
> This fork changed the relay to carry `context_percent` in room metadata (`relay/src/rooms.rs`, `handlers/peer.rs`, `peers/registry.rs`). The upstream `jacobmoura7/remote-pi-relay` image predates that, so the session-info context-window row silently stops appearing.

```bash
# from the repository root
docker build -t remote-pi-relay ./relay
docker run -d --name remote-pi-relay -p 3000:3000 \
  -v remote-pi-data:/data --restart unless-stopped remote-pi-relay
```

Bare metal instead of Docker: `cd relay && cargo build --release` and run `target/release/relay`.

---

## What's in this repo

| Package | Stack | Role | Maintained here |
|---|---|---|---|
| [`app/`](./app) | Flutter (Android / iOS) | Mobile client | ✅ yes |
| [`pi-extension/`](./pi-extension) | Node + TypeScript | Pi extension exposing `/remote-pi` | ✅ yes |
| [`relay/`](./relay) | Rust + Tokio | WebSocket routing + signed mesh membership storage | ✅ yes |
| [`cockpit/`](./cockpit) | Flutter desktop + Rust | Upstream desktop client and `cockpit-server` | ❌ no — unsupported, see above |
| [`site/`](./site) | NextJS | Landing page + legal pages | ❌ upstream only |
| [`scripts/`](./scripts) | Shell | Helper scripts (e.g. Docker APK builds) | only `docker-build-apk.sh` |

Contributor and agent engineering standards live in **[`AGENTS.md`](./AGENTS.md)**.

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
