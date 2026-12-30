import { webSocket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { asNumber, asOptString, asRecord, JsonRecord } from '../../common/Json';
import { Log } from '../../common/Logger';
import { allowsReadOnly, CmuxEvent, decodeEvent } from '../../model/CmuxProtocol';

export enum ConnState {
  Disconnected = 0,
  Connecting = 1,
  Connected = 2
}

export interface RpcError {
  code: string;
  message: string;
}

export interface RpcRequest {
  id: number;
  method: string;
  params: Object | null;
}

export interface RpcResult {
  ok: boolean;
  result: Object | null;
  error: RpcError | null;
}

/** The gateway's links to cmux, relayed in hello and upstream_state frames. */
export interface UpstreamState {
  rpcConnected: boolean;
  eventsConnected: boolean;
  refused: boolean;
  hint: string;
  hostStatus: Object | null;
}

interface AuthHeaders {
  Authorization: string;
}

interface PendingCall {
  resolve: (value: RpcResult) => void;
  method: string;
  timer: number;
}

export type EventHandler = (event: CmuxEvent) => void;
export type StateHandler = (state: ConnState, detail: string) => void;
export type UpstreamHandler = (state: UpstreamState) => void;

const REQUEST_TIMEOUT_MS: number = 20000;
const RECONNECT_MIN_MS: number = 1000;
const RECONNECT_MAX_MS: number = 15000;
// How long an open socket that reported an error gets to close on its own.
const ERROR_CLOSE_GRACE_MS: number = 3000;

export function rpcOk(result: Object | null): RpcResult {
  const r: RpcResult = { ok: true, result: result, error: null };
  return r;
}

export function rpcFail(code: string, message: string): RpcResult {
  const e: RpcError = { code: code, message: message };
  const r: RpcResult = { ok: false, result: null, error: e };
  return r;
}

/**
 * One WebSocket to the Mac's gateway. Requests are JSON lines multiplexed by
 * numeric id; events and gateway notifications arrive as frames with a "type".
 * The connection reconnects by itself while it is wanted.
 */
export class CmuxConnection {
  onEvent: EventHandler | null = null;
  onState: StateHandler | null = null;
  onUpstream: UpstreamHandler | null = null;
  /**
   * While set, request() refuses everything that could change something on
   * the Mac (see allowsReadOnly) before it leaves the phone.
   */
  readOnly: boolean = false;

  private ws: webSocket.WebSocket | null = null;
  private host: string = '';
  private port: number = 0;
  private token: string = '';
  private nextId: number = 1;
  private pending: Map<number, PendingCall> = new Map<number, PendingCall>();
  private stateValue: ConnState = ConnState.Disconnected;
  private wantConnected: boolean = false;
  private reconnectTimer: number = -1;
  private reconnectDelay: number = RECONNECT_MIN_MS;
  /** Bumped on every open/close so callbacks from an old socket are ignored. */
  private session: number = 0;
  private lastError: string = '';

  get state(): ConnState {
    return this.stateValue;
  }

  get isConnected(): boolean {
    return this.stateValue === ConnState.Connected;
  }

  async connect(host: string, port: number, token: string): Promise<void> {
    this.host = host;
    this.port = port;
    this.token = token;
    this.wantConnected = true;
    this.clearReconnect();
    if (this.stateValue === ConnState.Connected || this.stateValue === ConnState.Connecting) {
      return;
    }
    await this.open();
  }

  disconnect(): void {
    this.wantConnected = false;
    this.clearReconnect();
    const ws = this.ws;
    this.ws = null;
    this.session++;
    if (ws !== null) {
      this.dispose(ws);
    }
    this.failAllPending('gateway_upstream_down', 'disconnected');
    if (this.stateValue !== ConnState.Disconnected) {
      this.stateValue = ConnState.Disconnected;
      this.notifyState('');
    }
  }

  /** Drops a socket that is no longer ours. A socket that never opened rejects the close, which is fine. */
  private dispose(ws: webSocket.WebSocket): void {
    try {
      // off() has no argument-less overload: unsubscribe each event by name.
      ws.off('open');
      ws.off('message');
      ws.off('close');
      ws.off('error');
      ws.close({ code: 1000, reason: 'client closed' }).catch((err: BusinessError) => {
        Log.debug('close: ' + err.message);
      });
    } catch (e) {
      Log.debug('close threw');
    }
  }

  /** Sends a request and resolves with the gateway's response frame. */
  request(method: string, params: Object | null): Promise<RpcResult> {
    return new Promise<RpcResult>((resolve, reject) => {
      if (this.readOnly && !allowsReadOnly(method, params)) {
        resolve(rpcFail('read_only', method + ' is not sent: this pairing is read-only'));
        return;
      }
      const ws = this.ws;
      if (ws === null || !this.isConnected) {
        resolve(rpcFail('gateway_upstream_down', 'not connected to the gateway'));
        return;
      }
      const id = this.nextId;
      this.nextId++;
      const req: RpcRequest = { id: id, method: method, params: params };
      const call: PendingCall = {
        resolve: resolve,
        method: method,
        timer: -1
      };
      call.timer = setTimeout(() => {
        if (this.pending.has(id)) {
          this.pending.delete(id);
          resolve(rpcFail('gateway_timeout', method + ' timed out'));
        }
      }, REQUEST_TIMEOUT_MS);
      this.pending.set(id, call);
      ws.send(JSON.stringify(req)).then((sent: boolean) => {
        if (!sent) {
          Log.warn('send reported failure for ' + method);
        }
      }).catch((err: BusinessError) => {
        const pending = this.pending.get(id);
        if (pending !== undefined) {
          this.pending.delete(id);
          clearTimeout(pending.timer);
          pending.resolve(rpcFail('gateway_send_failed', err.message));
        }
      });
    });
  }

  private open(): Promise<void> {
    this.session++;
    const session = this.session;
    this.setState(ConnState.Connecting, '');
    const ws = webSocket.createWebSocket();
    this.ws = ws;
    const host = this.host.indexOf(':') >= 0 ? '[' + this.host + ']' : this.host;
    const url = 'ws://' + host + ':' + this.port.toString() + '/ws';

    return new Promise<void>((resolve, reject) => {
      let settled = false;
      ws.on('open', (err: BusinessError, value: Object) => {
        if (session !== this.session) {
          return;
        }
        if (settled) {
          return;
        }
        settled = true;
        this.reconnectDelay = RECONNECT_MIN_MS;
        this.setState(ConnState.Connected, '');
        resolve();
      });
      ws.on('message', (err: BusinessError, value: string | ArrayBuffer) => {
        if (session !== this.session || err) {
          return;
        }
        this.handleMessage(value);
      });
      ws.on('close', (err: BusinessError, value: webSocket.CloseResult) => {
        if (session !== this.session) {
          return;
        }
        this.handleClosed(session, 'closed (' + value.code.toString() + ')');
        if (!settled) {
          settled = true;
          reject(new Error('connection closed during handshake'));
        }
      });
      ws.on('error', (err: BusinessError) => {
        if (session !== this.session) {
          return;
        }
        // The error usually carries no message on HarmonyOS, so one is made up.
        let reason = 'websocket error';
        if (typeof err.message === 'string' && err.message !== '') {
          reason = err.message;
        }
        // A close event normally follows; remember why for the status line.
        this.lastError = reason;
        Log.warn('websocket error: ' + reason);
        if (!settled) {
          // On HarmonyOS 7.0 a failed connect reports this error and never
          // closes (seen on the emulator, 2026-12-30): ending the attempt here
          // is what lets the retry start; otherwise the app sits in
          // "Connecting…" for good.
          settled = true;
          this.handleClosed(session, reason);
          this.dispose(ws);
          reject(new Error(reason));
          return;
        }
        // An error on an open connection is followed by close, but a socket
        // that only errors must not stay "Connected" for good either.
        setTimeout((): void => {
          if (session === this.session && this.ws === ws && this.isConnected) {
            this.handleClosed(session, 'error without close');
          }
        }, ERROR_CLOSE_GRACE_MS);
      });
      const headers: AuthHeaders = { Authorization: 'Bearer ' + this.token };
      const options: webSocket.WebSocketRequestOptions = { header: headers };
      ws.connect(url, options).catch((err: BusinessError) => {
        if (session !== this.session) {
          return;
        }
        this.handleClosed(session, err.message);
        if (!settled) {
          settled = true;
          reject(new Error(err.message));
        }
      });
    });
  }

  private handleClosed(session: number, reason: string): void {
    if (session !== this.session) {
      return;
    }
    this.ws = null;
    if (this.stateValue === ConnState.Disconnected) {
      return;
    }
    const detail = reason !== '' ? reason : this.lastError;
    this.failAllPending('gateway_upstream_down', 'connection to the gateway lost');
    this.setState(ConnState.Disconnected, detail);
    if (this.wantConnected) {
      this.scheduleReconnect();
    }
  }

  private scheduleReconnect(): void {
    this.clearReconnect();
    const delay = this.reconnectDelay;
    this.reconnectDelay = Math.min(RECONNECT_MAX_MS, this.reconnectDelay * 2);
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = -1;
      if (!this.wantConnected) {
        return;
      }
      this.open().catch((err: Error) => {
        Log.info('reconnect attempt failed: ' + err.message);
      });
    }, delay);
  }

  private clearReconnect(): void {
    if (this.reconnectTimer !== -1) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
  }

  private setState(state: ConnState, detail: string): void {
    this.stateValue = state;
    this.notifyState(detail);
  }

  private notifyState(detail: string): void {
    if (this.onState !== null) {
      this.onState(this.stateValue, detail);
    }
  }

  private failAllPending(code: string, message: string): void {
    if (this.pending.size === 0) {
      return;
    }
    const calls: PendingCall[] = [];
    this.pending.forEach((call: PendingCall) => {
      calls.push(call);
    });
    this.pending.clear();
    for (const call of calls) {
      clearTimeout(call.timer);
      call.resolve(rpcFail(code, message));
    }
  }

  private handleMessage(value: string | ArrayBuffer): void {
    let text = '';
    if (typeof value === 'string') {
      text = value as string;
    } else {
      try {
        text = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(value as ArrayBuffer));
      } catch (e) {
        return;
      }
    }
    if (text.length === 0) {
      return;
    }
    let parsed: Object;
    try {
      parsed = JSON.parse(text) as Object;
    } catch (e) {
      Log.warn('dropping a non-JSON frame');
      return;
    }
    const rec = asRecord(parsed);
    if (rec === null) {
      return;
    }
    const type = asOptString(rec['type']);
    if (type !== null) {
      if (type === 'gateway') {
        this.dispatchGateway(rec);
      } else if (type === 'event') {
        const ev = decodeEvent(rec);
        if (ev !== null && this.onEvent !== null) {
          this.onEvent(ev);
        }
      }
      return;
    }
    const idRaw = rec['id'];
    if (typeof idRaw !== 'number') {
      return;
    }
    const id = idRaw as number;
    const call = this.pending.get(id);
    if (call === undefined) {
      return;
    }
    this.pending.delete(id);
    clearTimeout(call.timer);
    call.resolve(decodeRpcResult(rec));
  }

  private dispatchGateway(rec: JsonRecord): void {
    const event = asOptString(rec['event']);
    if (event !== 'hello' && event !== 'upstream_state') {
      return;
    }
    let upRec = asRecord(rec['data']);
    const nested = upRec === null ? null : asRecord(upRec['upstream']);
    if (nested !== null) {
      upRec = nested;
    }
    const up: UpstreamState = {
      rpcConnected: false,
      eventsConnected: false,
      refused: false,
      hint: '',
      hostStatus: null
    };
    if (upRec !== null) {
      up.rpcConnected = upRec['rpc_connected'] === true;
      up.eventsConnected = upRec['events_connected'] === true;
      up.refused = upRec['refused'] === true;
      up.hint = asOptString(upRec['hint']) ?? '';
      up.hostStatus = asRecord(upRec['host_status']);
    }
    if (this.onUpstream !== null) {
      this.onUpstream(up);
    }
  }
}

function decodeRpcResult(rec: JsonRecord): RpcResult {
  if (rec['ok'] === true) {
    const raw = rec['result'];
    return rpcOk(raw === undefined ? null : raw);
  }
  const errRec = asRecord(rec['error']);
  const err: RpcError = {
    code: errRec === null ? 'unknown' : asOptString(errRec['code']) ?? 'unknown',
    message: errRec === null ? '' : asOptString(errRec['message']) ?? ''
  };
  const r: RpcResult = { ok: false, result: null, error: err };
  return r;
}

/** Helper for tests and diagnostics: extracts the numeric id of a response frame. */
export function frameId(rec: JsonRecord): number {
  const idRaw = rec['id'];
  return typeof idRaw === 'number' ? asNumber(idRaw) : -1;
}
