import { homedir } from "node:os";
import { resolveRelayUrl, resolveTailscaleRelayUrl, toWebSocketUrl } from "../config.js";
import { assertAllowedPath, getAllowedRoots, listSubdirectories } from "../folders/allowlist.js";
import { handleHostShutdown } from "../host/power.js";
import { getOrCreateEd25519Keypair, listPeers } from "../pairing/storage.js";
import { roomIdFor } from "../rooms.js";
import { RelayClient, RoomAlreadyOpenError } from "../transport/relay_client.js";
import { addDaemonInstance, listDaemons } from "./registry.js";

/**
 * Reserved room id for `pi-supervisord` on the relay.
 *
 * Connecting the supervisor itself as a lightweight control room lets the
 * mobile app browse allowed folders, start/close daemon sessions, and shut
 * down the Mac even when 0 Pi sessions are running (e.g. right after boot).
 * The app hides this room from the Home session list and falls back to it in
 * `ConnectionManager.requestRoomId` when no normal session room is online.
 */
export const SUPERVISOR_ROOM_ID = "__supervisor__";

const RECONNECT_BACKOFFS_MS = [2_000, 5_000, 15_000, 30_000, 60_000];

export interface SupervisorRelayCallbacks {
  startDaemon(id: string, fresh?: boolean): void;
  unregisterDaemon(id: string): void | Promise<void>;
}

interface RelayEnvelope {
  peer?: string;
  room?: string;
  ct?: string;
}

interface IncomingHostMsg {
  type?: string;
  id?: string;
  path?: string;
  cwd?: string;
  name?: string;
  room_id?: string;
}

export class SupervisorRelayBridge {
  private client: RelayClient | null = null;
  private stopped = false;
  private reconnectTimer: ReturnType<typeof setTimeout> | null = null;
  private reconnectAttempt = 0;

  constructor(private readonly callbacks: SupervisorRelayCallbacks) {}

  start(): void {
    this.stopped = false;
    void this._connect();
  }

  stop(): void {
    this.stopped = true;
    if (this.reconnectTimer !== null) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = null;
    }
    if (this.client) {
      this.client.removeAllListeners();
      this.client.close();
      this.client = null;
    }
  }

  private _scheduleReconnect(): void {
    if (this.stopped || this.reconnectTimer !== null) return;
    const delay =
      RECONNECT_BACKOFFS_MS[Math.min(this.reconnectAttempt, RECONNECT_BACKOFFS_MS.length - 1)]!;
    this.reconnectAttempt++;
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = null;
      void this._connect();
    }, delay);
  }

  private async _connect(): Promise<void> {
    if (this.stopped) return;
    const resolved = resolveRelayUrl();
    if (!resolved.url) {
      this._scheduleReconnect();
      return;
    }
    try {
      const keypair = await getOrCreateEd25519Keypair();
      if (this.stopped) return;
      const wsUrl = toWebSocketUrl(resolved.url);
      const client = new RelayClient(wsUrl, keypair);
      this.client = client;

      client.on("message", (line: string) => {
        void this._onEnvelope(client, line);
      });
      client.on("close", () => {
        if (this.client === client) this.client = null;
        this._scheduleReconnect();
      });
      client.on("error", () => {
        // Close event drives reconnect.
      });

      await client.connect({
        roomId: SUPERVISOR_ROOM_ID,
        roomMeta: { name: "pi-supervisord", cwd: homedir() },
      });
      this.reconnectAttempt = 0;
    } catch (err) {
      if (this.client) {
        this.client.removeAllListeners();
        this.client.close();
        this.client = null;
      }
      if (err instanceof RoomAlreadyOpenError) {
        // Another supervisor instance already holds the control room.
        return;
      }
      this._scheduleReconnect();
    }
  }

  private _sendTo(client: RelayClient, peer: string, room: string | undefined, payload: unknown): void {
    const envelope: Record<string, unknown> = {
      peer,
      // Wire format is base64-encoded JSON — matches the app's WsTransport
      // (`ct: base64.encode(bytes)`, decodes with `_b64Decode`).
      ct: Buffer.from(JSON.stringify(payload), "utf8").toString("base64"),
    };
    if (room) envelope["room"] = room;
    client.send(JSON.stringify(envelope));
  }

  private async _onEnvelope(client: RelayClient, line: string): Promise<void> {
    let env: RelayEnvelope;
    try {
      env = JSON.parse(line) as RelayEnvelope;
    } catch {
      return;
    }
    if (typeof env.peer !== "string" || typeof env.ct !== "string") return;

    // Only accept requests from paired owner peers.
    let peers: Awaited<ReturnType<typeof listPeers>>;
    try {
      peers = await listPeers();
    } catch {
      return;
    }
    const allowed = peers.some((p) => p.remote_epk === env.peer);
    if (!allowed) return;

    let msg: IncomingHostMsg;
    try {
      // Inbound `ct` is base64-encoded JSON (app WsTransport.
      // send → `ct: base64.encode(data)`). Parsing it directly as JSON was
      // silently dropping every app request.
      const plaintext = Buffer.from(env.ct, "base64").toString("utf8");
      msg = JSON.parse(plaintext) as IncomingHostMsg;
    } catch {
      return;
    }
    if (!msg || typeof msg.type !== "string" || typeof msg.id !== "string") return;

    console.log(
      `[pi-supervisord] bridge rx type=${msg.type} room=${env.room ?? "-"} peer=…${env.peer.slice(-8)}`,
    );

    const peer = env.peer;
    const room = env.room ?? SUPERVISOR_ROOM_ID;
    const send = (payload: unknown) => this._sendTo(client, peer, room, payload);

    switch (msg.type) {
      case "folders_list": {
        try {
          const result = listSubdirectories(msg.path, getAllowedRoots());
          send({
            type: "folders_list_result",
            in_reply_to: msg.id,
            path: result.path,
            entries: result.entries,
          });
        } catch (err) {
          send({
            type: "action_error",
            in_reply_to: msg.id,
            action: "folders_list",
            error: err instanceof Error ? err.message : String(err),
          });
        }
        break;
      }
      case "session_open_folder": {
        try {
          if (typeof msg.cwd !== "string" || msg.cwd.length === 0) {
            throw new Error("Missing cwd");
          }
          const resolvedCwd = assertAllowedPath(msg.cwd, getAllowedRoots());
          const { id } = addDaemonInstance(resolvedCwd, msg.name);
          this.callbacks.startDaemon(id, true);
          send({
            type: "action_ok",
            in_reply_to: msg.id,
            action: "session_open_folder",
          });
        } catch (err) {
          send({
            type: "action_error",
            in_reply_to: msg.id,
            action: "session_open_folder",
            error: err instanceof Error ? err.message : String(err),
          });
        }
        break;
      }
      case "session_close": {
        try {
          const forCwd = listDaemons().filter((d) => d.cwd === msg.cwd);
          let entry: { id: string; cwd: string; name: string } | undefined = forCwd[0];
          if (msg.room_id !== undefined) {
            entry = forCwd.find((d) => roomIdFor(d.cwd, d.name) === msg.room_id);
            if (!entry) {
              send({ type: "action_ok", in_reply_to: msg.id, action: "session_close" });
              return;
            }
          }
          if (!entry) {
            throw new Error(
              "This session is not a daemon managed by pi-supervisord on this Mac",
            );
          }
          await this.callbacks.unregisterDaemon(entry.id);
          send({ type: "action_ok", in_reply_to: msg.id, action: "session_close" });
        } catch (err) {
          send({
            type: "action_error",
            in_reply_to: msg.id,
            action: "session_close",
            error: err instanceof Error ? err.message : String(err),
          });
        }
        break;
      }
      case "get_tailscale_url": {
        send({
          type: "tailscale_url",
          in_reply_to: msg.id,
          url: resolveTailscaleRelayUrl(),
        });
        break;
      }
      case "host_shutdown": {
        handleHostShutdown((m) => send(m), msg.id, { abortTurn: () => {} });
        break;
      }
      default:
        break;
    }
  }
}
