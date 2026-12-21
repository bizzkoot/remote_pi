// Plan/73 — file download stream (app → Pi).
//
// The app asks for a file that lives inside this session's project folder
// (cwd); we stream it back as base64 chunks over the existing opaque
// app↔Pi channel. Sandbox = the cwd (no prompt on the Mac): the only
// authorisation gate is the realpath prefix check in `_resolveTarget`.
//
// Stop-and-wait: one `file_chunk` in flight, the next one only after a
// `file_ack` with the same seq. That gives backpressure (never more than one
// frame queued) and resume (the app re-requests with a bigger offset).

import { createHash } from "node:crypto";
import { createReadStream } from "node:fs";
import { open, realpath, stat } from "node:fs/promises";
import { basename, resolve, sep } from "node:path";

import type { FileErrorReason, ServerMessage } from "../protocol/types.js";

/** 1.5 MiB — múltiplo de 3 (base64 limpo) e o JSON interno fica sob o teto
 *  de 4 MiB por frame do `ct` (relay/src/protocol/outer.rs). */
export const DEFAULT_CHUNK_BYTES = 1572864;

/** Teto de segurança (decisão #2: sem limite prático, mas nada de 100 GB). */
export const MAX_FILE_BYTES = 1024 * 1024 * 1024;

/** Sem `file_ack` nesse tempo → aborta; o app retoma com um offset maior. */
export const ACK_TIMEOUT_MS = 60_000;

export interface FileServerOptions {
  /** Pasta do projeto desta sessão — raiz do sandbox. */
  cwd: string;
  /** Entrega um frame ao owner que pediu (não é broadcast). */
  send: (msg: ServerMessage) => void;
  chunkBytes?: number;
  ackTimeoutMs?: number;
}

export interface FileRequestMsg {
  id: string;
  path: string;
  offset?: number;
}

type Handle = Awaited<ReturnType<typeof open>>;

type Active = {
  id: string;
  sha256: string;
  pos: number;
  size: number;
  seq: number;
  pendingSeq: number | null;
  timer: NodeJS.Timeout | null;
  handle: Handle;
};

type Resolved =
  | { ok: true; path: string; size: number; sha256: string }
  | { ok: false; reason: FileErrorReason };

export class FileServer {
  private readonly _cwd: string;
  private readonly _send: (msg: ServerMessage) => void;
  private readonly _chunkBytes: number;
  private readonly _ackTimeoutMs: number;
  private _active: Active | null = null;
  /** sha256 do arquivo inteiro por caminho (retomada não recomputa). */
  private readonly _shaCache = new Map<string, string>();

  constructor(opts: FileServerOptions) {
    this._cwd = opts.cwd;
    this._send = opts.send;
    this._chunkBytes = opts.chunkBytes ?? DEFAULT_CHUNK_BYTES;
    this._ackTimeoutMs = opts.ackTimeoutMs ?? ACK_TIMEOUT_MS;
  }

  /** Um pedido em voo por sessão; concorrente vira `file_error`. */
  async handleRequest(msg: FileRequestMsg): Promise<void> {
    if (this._active) {
      this._send({ type: "file_error", id: msg.id, reason: "io_error" });
      return;
    }

    const resolved = await this._resolveTarget(msg.path);
    if (!resolved.ok) {
      this._send({ type: "file_error", id: msg.id, reason: resolved.reason });
      return;
    }

    let handle: Handle;
    try {
      handle = await open(resolved.path, "r");
    } catch {
      this._send({ type: "file_error", id: msg.id, reason: "io_error" });
      return;
    }

    const pos = Math.max(0, Math.min(Math.floor(msg.offset ?? 0), resolved.size));
    const active: Active = {
      id: msg.id,
      sha256: resolved.sha256,
      pos,
      size: resolved.size,
      seq: 0,
      pendingSeq: null,
      timer: null,
      handle,
    };
    this._active = active;
    this._send({
      type: "file_meta",
      id: msg.id,
      name: basename(resolved.path),
      size: resolved.size,
      sha256: resolved.sha256,
      chunk_bytes: this._chunkBytes,
      offset: pos,
    });
    await this._sendNext(active);
  }

  handleAck(msg: { target_id: string; seq: number }): void {
    const active = this._active;
    if (!active || active.id !== msg.target_id) return;
    if (active.pendingSeq === null || active.pendingSeq !== msg.seq) return;
    this._clearTimer(active);
    active.pendingSeq = null;
    active.seq += 1;
    void this._sendNext(active);
  }

  handleCancel(msg: { target_id: string }): void {
    const active = this._active;
    if (!active || active.id !== msg.target_id) return;
    void this._finish(active);
  }

  /** Room morreu / owner desconectou: solta o handle sem mandar mais nada. */
  abortAll(): void {
    const active = this._active;
    if (!active) return;
    void this._finish(active);
  }

  private async _sendNext(active: Active): Promise<void> {
    if (this._active !== active) return;

    if (active.pos >= active.size) {
      const lastSeq = active.seq > 0 ? active.seq - 1 : 0;
      const sha256 = active.sha256;
      await this._finish(active);
      this._send({ type: "file_end", id: active.id, seq: lastSeq, sha256 });
      return;
    }

    const len = Math.min(this._chunkBytes, active.size - active.pos);
    const buf = Buffer.allocUnsafe(len);
    let bytesRead = 0;
    try {
      ({ bytesRead } = await active.handle.read(buf, 0, len, active.pos));
    } catch {
      await this._fail(active, "io_error");
      return;
    }
    if (this._active !== active) return;
    if (bytesRead === 0) {
      // Arquivo encolheu no meio do caminho — melhor avisar do que truncar.
      await this._fail(active, "io_error");
      return;
    }

    const seq = active.seq;
    active.pos += bytesRead;
    active.pendingSeq = seq;
    this._send({
      type: "file_chunk",
      id: active.id,
      seq,
      data: buf.subarray(0, bytesRead).toString("base64"),
    });
    active.timer = setTimeout(() => {
      if (this._active === active && active.pendingSeq === seq) {
        void this._fail(active, "io_error");
      }
    }, this._ackTimeoutMs);
    active.timer.unref?.();
  }

  private async _fail(active: Active, reason: FileErrorReason): Promise<void> {
    await this._finish(active);
    this._send({ type: "file_error", id: active.id, reason });
  }

  private async _finish(active: Active): Promise<void> {
    this._clearTimer(active);
    if (this._active === active) this._active = null;
    try {
      await active.handle.close();
    } catch {
      /* handle já fechado — nada a fazer */
    }
  }

  private _clearTimer(active: Active): void {
    if (active.timer) {
      clearTimeout(active.timer);
      active.timer = null;
    }
  }

  /** Resolve o alvo dentro do sandbox; erro vira o motivo do `file_error`. */
  private async _resolveTarget(rawPath: string): Promise<Resolved> {
    let rootReal: string;
    try {
      rootReal = await realpath(this._cwd);
    } catch {
      return { ok: false, reason: "io_error" };
    }

    let targetReal: string;
    try {
      targetReal = await realpath(resolve(this._cwd, rawPath));
    } catch {
      return { ok: false, reason: "not_found" };
    }
    if (targetReal !== rootReal && !targetReal.startsWith(rootReal + sep)) {
      return { ok: false, reason: "outside_cwd" };
    }

    let st;
    try {
      st = await stat(targetReal);
    } catch {
      return { ok: false, reason: "not_found" };
    }
    if (st.isDirectory()) return { ok: false, reason: "is_dir" };
    if (!st.isFile()) return { ok: false, reason: "io_error" };
    if (st.size > MAX_FILE_BYTES) return { ok: false, reason: "too_large" };

    const cacheKey = `${targetReal}:${st.size}:${st.mtimeMs}`;
    const cached = this._shaCache.get(cacheKey);
    let sha256 = cached;
    if (!sha256) {
      sha256 = await this._sha256File(targetReal);
      if (this._shaCache.size > 32) this._shaCache.clear();
      this._shaCache.set(cacheKey, sha256);
    }
    return { ok: true, path: targetReal, size: st.size, sha256 };
  }

  private _sha256File(path: string): Promise<string> {
    return new Promise((resolvePromise, rejectPromise) => {
      const hash = createHash("sha256");
      const stream = createReadStream(path);
      stream.on("data", (chunk) => hash.update(chunk));
      stream.on("error", rejectPromise);
      stream.on("end", () => resolvePromise(hash.digest("hex")));
    });
  }
}
