// Regression: the supervisor bridge must speak the app's envelope format —
// `ct` is base64-encoded JSON both ways (WsTransport sends
// `ct: base64.encode(bytes)` and decodes with `_b64Decode`). Parsing `ct` as
// raw JSON silently dropped every app request to `__supervisor__`.

import { describe, expect, test, vi } from "vitest";

vi.mock("../config.js", () => ({
  resolveRelayUrl: () => ({ url: "http://192.168.1.50:3000", source: "config" }),
  resolveTailscaleRelayUrl: () => "http://100.64.0.5:3000",
  toWebSocketUrl: (u: string) => u,
}));
vi.mock("../pairing/storage.js", () => ({
  getOrCreateEd25519Keypair: async () => ({ publicKey: new Uint8Array(32), secretKey: new Uint8Array(32) }),
  listPeers: async () => [{ name: "phone", remote_epk: "PHONE=", paired_at: "2026-01-01T00:00:00Z" }],
}));
vi.mock("../host/power.js", () => ({ handleHostShutdown: () => {} }));
vi.mock("../folders/allowlist.js", () => ({
  assertAllowedPath: (p: string) => p,
  getAllowedRoots: () => ["/"],
  listSubdirectories: () => ({ path: "/", entries: [] }),
}));
vi.mock("./registry.js", () => ({
  addDaemonInstance: () => ({ id: "d1" }),
  listDaemons: () => [],
}));

const { SupervisorRelayBridge } = await import("./relay_bridge.js");

function fakeClient() {
  const sent: string[] = [];
  return { sent, send: (line: string) => sent.push(line) };
}

async function dispatch(envelope: Record<string, unknown>) {
  const bridge = new SupervisorRelayBridge({
    startDaemon: () => {},
    unregisterDaemon: () => {},
  });
  const client = fakeClient();
  // Private but this is the exact entry point the relay WS calls.
  await (bridge as unknown as {
    _onEnvelope(c: unknown, line: string): Promise<void>;
  })._onEnvelope(client, JSON.stringify(envelope));
  return client.sent.map((l) => JSON.parse(l) as Record<string, unknown>);
}

describe("SupervisorRelayBridge envelope encoding", () => {
  test("decodes a base64 `ct` request and replies with base64 `ct`", async () => {
    const ct = Buffer.from(
      JSON.stringify({ type: "get_tailscale_url", id: "req1" }),
      "utf8",
    ).toString("base64");

    const sent = await dispatch({ peer: "PHONE=", room: "phone-room", ct });

    expect(sent).toHaveLength(1);
    expect(sent[0]!["room"]).toBe("phone-room");
    const reply = JSON.parse(
      Buffer.from(sent[0]!["ct"] as string, "base64").toString("utf8"),
    );
    expect(reply).toEqual({
      type: "tailscale_url",
      in_reply_to: "req1",
      url: "http://100.64.0.5:3000",
    });
  });

  test("ignores an unpaired peer", async () => {
    const ct = Buffer.from(
      JSON.stringify({ type: "get_tailscale_url", id: "req1" }),
      "utf8",
    ).toString("base64");
    const sent = await dispatch({ peer: "STRANGER=", room: "r", ct });
    expect(sent).toHaveLength(0);
  });
});
