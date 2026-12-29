import { createHash } from "node:crypto";
import {
  mkdirSync,
  mkdtempSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";

import type { ServerMessage } from "../protocol/types.js";
import { ACK_TIMEOUT_MS, FileServer } from "./serve.js";

let root: string;
let cwd: string;
let outside: string;

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), "rp-files-"));
  cwd = join(root, "project");
  outside = join(root, "outside");
  mkdirSync(cwd, { recursive: true });
  mkdirSync(outside, { recursive: true });
});

afterEach(() => {
  rmSync(root, { recursive: true, force: true });
  vi.useRealTimers();
});

function sha256(buf: Buffer): string {
  return createHash("sha256").update(buf).digest("hex");
}

function makeServer(chunkBytes = 300, ackTimeoutMs = ACK_TIMEOUT_MS) {
  const frames: ServerMessage[] = [];
  const server = new FileServer({
    cwd,
    send: (m) => frames.push(m),
    chunkBytes,
    ackTimeoutMs,
  });
  return { server, frames };
}

/** Ack the last chunk (if any) and let the async read settle. */
async function ackLast(server: FileServer, frames: ServerMessage[]) {
  const last = frames[frames.length - 1];
  if (last?.type !== "file_chunk") return false;
  server.handleAck({ target_id: last.id, seq: last.seq });
  await new Promise((r) => setImmediate(r));
  await new Promise((r) => setImmediate(r));
  return true;
}

async function drain(server: FileServer, frames: ServerMessage[]) {
  while (await ackLast(server, frames)) {
    /* avança um chunk por ack */
  }
}

describe("FileServer", () => {
  test("happy path: meta → chunks → end, bytes e sha conferem", async () => {
    const body = Buffer.alloc(1000);
    for (let i = 0; i < body.length; i++) body[i] = i % 251;
    writeFileSync(join(cwd, "app.bin"), body);

    const { server, frames } = makeServer();
    await server.handleRequest({ id: "fq-1", path: "app.bin" });
    await drain(server, frames);

    const meta = frames[0];
    expect(meta).toMatchObject({
      type: "file_meta",
      id: "fq-1",
      name: "app.bin",
      size: 1000,
      chunk_bytes: 300,
      offset: 0,
      sha256: sha256(body),
    });

    const chunks = frames.filter((f) => f.type === "file_chunk");
    expect(chunks.map((c) => c.seq)).toEqual([0, 1, 2, 3]);
    const assembled = Buffer.concat(
      chunks.map((c) => Buffer.from(c.data, "base64")),
    );
    expect(assembled.equals(body)).toBe(true);
    expect(sha256(assembled)).toBe(sha256(body));
    expect(frames[frames.length - 1]).toEqual({
      type: "file_end",
      id: "fq-1",
      seq: 3,
      sha256: sha256(body),
    });
  });

  test("resume: offset no meio → chunks a partir dali, seq recomeça em 0", async () => {
    const body = Buffer.from("0123456789".repeat(60)); // 600 bytes
    writeFileSync(join(cwd, "resume.bin"), body);

    const { server, frames } = makeServer();
    await server.handleRequest({ id: "fq-r", path: "resume.bin", offset: 300 });
    await drain(server, frames);

    const meta = frames[0];
    expect(meta).toMatchObject({ type: "file_meta", offset: 300 });
    const chunks = frames.filter((f) => f.type === "file_chunk");
    // 600 bytes - offset 300 = 300 bytes restantes = exatamente 1 chunk
    expect(chunks.map((c) => c.seq)).toEqual([0]);
    expect(
      Buffer.concat(chunks.map((c) => Buffer.from(c.data, "base64"))).equals(
        body.subarray(300),
      ),
    ).toBe(true);
  });

  test("sandbox: ../, absoluto fora do cwd e symlink que escapa → outside_cwd", async () => {
    writeFileSync(join(outside, "secret.txt"), "nope");
    symlinkSync(join(outside, "secret.txt"), join(cwd, "link.txt"));

    const { server, frames } = makeServer();
    await server.handleRequest({ id: "a", path: "../outside/secret.txt" });
    await server.handleRequest({ id: "b", path: join(outside, "secret.txt") });
    await server.handleRequest({ id: "c", path: "link.txt" });

    expect(frames).toEqual([
      { type: "file_error", id: "a", reason: "outside_cwd" },
      { type: "file_error", id: "b", reason: "outside_cwd" },
      { type: "file_error", id: "c", reason: "outside_cwd" },
    ]);
  });

  test("not_found e is_dir", async () => {
    mkdirSync(join(cwd, "sub"));
    const { server, frames } = makeServer();
    await server.handleRequest({ id: "m", path: "missing.txt" });
    await server.handleRequest({ id: "d", path: "sub" });
    expect(frames).toEqual([
      { type: "file_error", id: "m", reason: "not_found" },
      { type: "file_error", id: "d", reason: "is_dir" },
    ]);
  });

  test("stop-and-wait: só um chunk antes do ack; segundo pedido concorrente falha", async () => {
    const body = Buffer.alloc(1000, 7);
    writeFileSync(join(cwd, "big.bin"), body);

    const { server, frames } = makeServer();
    await server.handleRequest({ id: "fq-s", path: "big.bin" });
    await new Promise((r) => setImmediate(r));

    expect(frames.filter((f) => f.type === "file_chunk")).toHaveLength(1);

    await server.handleRequest({ id: "fq-2", path: "big.bin" });
    expect(frames[frames.length - 1]).toEqual({
      type: "file_error",
      id: "fq-2",
      reason: "io_error",
    });
  });

  test("ack timeout → io_error e nenhum frame depois", async () => {
    // Fake ONLY the timeout: a faked setImmediate/hrtime would also stall the
    // real fs read, and the ack timer could fire before the first chunk lands.
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    const body = Buffer.alloc(1000, 3);
    writeFileSync(join(cwd, "stall.bin"), body);

    const { server, frames } = makeServer(300, 1_000);
    await server.handleRequest({ id: "fq-t", path: "stall.bin" });
    // Let the real fs read land before advancing the FAKE clock; otherwise the
    // ack timeout can fire first under load and the chunk never gets sent.
    for (let i = 0; i < 500 && !frames.some((f) => f.type === "file_chunk"); i++) {
      await new Promise((r) => setImmediate(r));
    }
    await vi.advanceTimersByTimeAsync(1_500);
    // The timer callback fails async (awaits handle.close()), which the fake
    // clock doesn't drive — wait for the real I/O to emit the frame.
    for (let i = 0; i < 500 && frames[frames.length - 1]?.type !== "file_error"; i++) {
      await new Promise((r) => setImmediate(r));
    }

    expect(frames.filter((f) => f.type === "file_chunk")).toHaveLength(1);
    const last = frames[frames.length - 1];
    expect(last).toEqual({ type: "file_error", id: "fq-t", reason: "io_error" });
    const count = frames.length;
    await vi.advanceTimersByTimeAsync(60_000);
    expect(frames).toHaveLength(count);
  });

  test("cancel no meio → nenhum frame depois", async () => {
    const body = Buffer.alloc(1000, 9);
    writeFileSync(join(cwd, "cancel.bin"), body);

    const { server, frames } = makeServer();
    await server.handleRequest({ id: "fq-c", path: "cancel.bin" });
    await new Promise((r) => setImmediate(r));
    const count = frames.length;

    server.handleCancel({ target_id: "fq-c" });
    await new Promise((r) => setImmediate(r));
    // ack tardio do chunk que já estava em voo não ressuscita a transferência
    server.handleAck({ target_id: "fq-c", seq: 0 });
    await new Promise((r) => setImmediate(r));

    expect(frames).toHaveLength(count);
  });

  test("arquivo vazio: meta seguido de end", async () => {
    writeFileSync(join(cwd, "empty.bin"), "");
    const { server, frames } = makeServer();
    await server.handleRequest({ id: "fq-e", path: "empty.bin" });
    expect(frames.map((f) => f.type)).toEqual(["file_meta", "file_end"]);
  });
});
