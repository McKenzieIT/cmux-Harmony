#!/usr/bin/env node
'use strict';
// Read-only live check against a running gateway and the real cmux behind it.
//
// The probe connects the way a phone does and calls only methods that change
// nothing on the Mac: send() refuses anything outside READ_ONLY, so it can
// never type into a terminal, select, create, rename or close a workspace,
// resize anything, or answer an approval. Every answer is decoded with the
// web client's real decoders (gateway/internal/web/static/proto.js) and
// checked against what both clients expect.
//
//   CMUX_HARMONY_HOST=192.168.1.10 CMUX_HARMONY_PORT=9477 CMUX_HARMONY_TOKEN=… \
//     node tools/live-probe.js [--seconds 10] [--capture FILE] [--scrollback N]
//
// With --capture the raw frames are written to FILE for
// `node tools/run-native-tests.js --capture FILE`, which runs the same frames
// through the native app's ArkTS decoders. A capture holds the Mac's real
// terminal text: keep it out of the repository.
//
// --scrollback N fetches one frame of the newest N history rows above the
// screen (anchor "screen" + max_scrollback_rows: N), the read a future
// "look back" would make, and keeps the whole frame in the capture so both
// decoders see a real scrollback_spans. It changes nothing on the Mac.

const fs = require('fs');
const path = require('path');
const P = require('../gateway/internal/web/static/proto.js');

const REQUEST_TIMEOUT_MS = 20000;
/** cmux captures a grid synchronously on its main thread per replay, so look at a few surfaces only. */
const MAX_REPLAYS = 3;
const UNKNOWN_METHOD_PROBE = 'cmux-harmony.probe.nonexistent';
const CAP_SCREEN_ANCHOR = 'terminal.render_grid.screen_anchor.v1';
const CAP_REPLAY = 'terminal.replay.v1';
const CAP_RENDER_GRID = 'terminal.render_grid.v1';
const ACTIONABLE_KINDS = ['permissionRequest', 'question', 'exitPlan'];

// The only methods the probe may send, each with the only params it may carry.
// mobile.terminal.replay keeps surface_id, anchor and max_scrollback_rows (a
// limit on the history in the answer) and drops everything else: a client_id
// or viewport here would take part in cmux's shared sizing and re-lay the
// terminal out on the Mac.
const READ_ONLY = {
  'gateway.status': () => ({}),
  'gateway.ping': () => ({}),
  'mobile.host.status': () => ({}),
  'mobile.workspace.list': () => ({}),
  'feed.list': () => ({ pending_only: true }),
  'mobile.terminal.replay': (p) => {
    const out = { surface_id: String(p.surface_id || ''), anchor: p.anchor === 'screen' ? 'screen' : 'viewport' };
    if (Number.isFinite(p.max_scrollback_rows)) out.max_scrollback_rows = Math.max(0, Math.floor(p.max_scrollback_rows));
    return out;
  }
};

// ---------------------------------------------------------------- args

function parseArgs(argv) {
  const out = { seconds: 10, capture: '', replays: MAX_REPLAYS, scrollback: 0 };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--seconds') out.seconds = Number(argv[++i]);
    else if (a === '--replays') out.replays = Number(argv[++i]);
    else if (a === '--capture') out.capture = argv[++i];
    else if (a.startsWith('--capture=')) out.capture = a.slice('--capture='.length);
    else if (a === '--scrollback') out.scrollback = Number(argv[++i]);
    else if (a.startsWith('--scrollback=')) out.scrollback = Number(a.slice('--scrollback='.length));
    else if (a === '-h' || a === '--help') out.help = true;
  }
  if (!(out.seconds >= 0)) out.seconds = 10;
  if (!(out.scrollback >= 1)) out.scrollback = 0;
  else out.scrollback = Math.floor(out.scrollback);
  return out;
}

const args = parseArgs(process.argv.slice(2));
const HOST = process.env.CMUX_HARMONY_HOST || '';
const PORT = Number(process.env.CMUX_HARMONY_PORT || '9477');
const TOKEN = process.env.CMUX_HARMONY_TOKEN || '';

if (args.help || !HOST || !TOKEN) {
  console.error('usage: CMUX_HARMONY_HOST=<mac> CMUX_HARMONY_PORT=<port> CMUX_HARMONY_TOKEN=<token> node tools/live-probe.js [--seconds N] [--replays N] [--capture FILE] [--scrollback N]');
  process.exit(2);
}

// ---------------------------------------------------------------- report

const findings = [];
function fail(msg) { findings.push({ level: 'FAIL', msg }); }
function warn(msg) { findings.push({ level: 'WARN', msg }); }
function info(msg) { findings.push({ level: 'INFO', msg }); }
function ok(msg) { findings.push({ level: 'OK', msg }); }

const typeOf = (v) => (v === null ? 'null' : Array.isArray(v) ? 'array' : typeof v);
const show = (s, n) => {
  const t = JSON.stringify(String(s));
  return t.length > n ? t.slice(0, n) + '…' : t;
};
const keysNotIn = (obj, known) => Object.keys(obj).filter((k) => !known.includes(k));

// ---------------------------------------------------------------- phone

/** One WebSocket to the gateway, speaking the same JSON frames as the clients. */
class Phone {
  constructor(url) {
    this.url = url;
    this.ws = null;
    this.nextId = 1;
    this.pending = new Map();
    this.onBroadcast = null;
  }

  open() {
    return new Promise((resolve, reject) => {
      const ws = new WebSocket(this.url);
      this.ws = ws;
      let settled = false;
      ws.addEventListener('error', () => {
        if (!settled) { settled = true; reject(new Error('could not connect to the gateway at ' + this.url)); }
      });
      ws.addEventListener('close', (ev) => {
        const err = new Error('gateway closed the connection (code ' + ev.code + (ev.reason ? ': ' + ev.reason : '') + ')');
        if (!settled) { settled = true; reject(err); }
        this.failAll(err);
      });
      ws.addEventListener('message', (ev) => {
        const text = typeof ev.data === 'string' ? ev.data : String(ev.data);
        let rec;
        try { rec = JSON.parse(text); } catch (e) { warn('non-JSON frame from the gateway: ' + show(text, 80)); return; }
        if (!settled) { settled = true; resolve(rec); return; }
        this.dispatch(rec, text.length);
      });
    });
  }

  dispatch(rec, bytes) {
    if (rec !== null && typeof rec === 'object' && typeof rec.id === 'number' && this.pending.has(rec.id)) {
      const p = this.pending.get(rec.id);
      this.pending.delete(rec.id);
      clearTimeout(p.timer);
      p.resolve({ frame: rec, bytes: bytes || 0, ms: Date.now() - p.at });
      return;
    }
    if (this.onBroadcast) this.onBroadcast(rec, bytes || 0);
  }

  /** Sends one read-only request; anything outside READ_ONLY throws before it leaves. */
  send(method, params) {
    const make = READ_ONLY[method];
    if (!make && method !== UNKNOWN_METHOD_PROBE) {
      return Promise.reject(new Error('refused to send ' + method + ': not a read-only method'));
    }
    const safe = make ? make(params || {}) : {};
    return new Promise((resolve, reject) => {
      if (!this.ws || this.ws.readyState !== 1) {
        reject(new Error('not connected'));
        return;
      }
      const id = this.nextId++;
      const p = { resolve, reject, at: Date.now(), timer: -1 };
      p.timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error(method + ' timed out after ' + REQUEST_TIMEOUT_MS + ' ms'));
      }, REQUEST_TIMEOUT_MS);
      this.pending.set(id, p);
      this.ws.send(JSON.stringify({ id, method, params: safe }));
    });
  }

  failAll(err) {
    for (const [, p] of this.pending) { clearTimeout(p.timer); p.reject(err); }
    this.pending.clear();
  }

  close() {
    this.failAll(new Error('closed'));
    if (this.ws) { try { this.ws.close(); } catch (e) { /* already closing */ } }
  }
}

// ---------------------------------------------------------------- checks

function checkHello(rec) {
  const dec = P.decodeGateway(rec);
  if (!dec || dec.event !== 'hello') {
    fail('the first frame was not the gateway hello: ' + show(JSON.stringify(rec), 120));
    return null;
  }
  const up = dec.upstream;
  const data = rec.data || {};
  info('gateway ' + data.gateway_version + ', protocol ' + data.protocol + ', listening on ' + data.listen + ', phones attached: ' + data.phones);
  if (up.refused || !up.rpcConnected) {
    fail('the gateway is not linked to cmux' + (up.refused ? ' (cmux refused it)' : '') + (up.hint ? ': ' + up.hint : ''));
  } else {
    ok('gateway is linked to cmux (rpc' + (up.eventsConnected ? ' + events' : ', events stream down') + ')');
  }
  if (!up.eventsConnected) warn('the event stream is not connected; the workspace list will only refresh on its 10 s poll');
  const host = P.decodeHostStatus(up.hostStatus);
  checkHostStatus(host, up.hostStatus, 'hello.host_status');
  return { dec, host, raw: rec };
}

function checkHostStatus(host, raw, where) {
  if (!host) { warn(where + ' is missing'); return; }
  const caps = host.capabilities;
  info('cmux ' + host.macAppVersion + ' on ' + JSON.stringify(host.macDisplayName) + ': ' + host.workspaceCount + ' workspaces, fidelity ' + host.terminalFidelity + ', ' + caps.length + ' capabilities');
  if (host.terminalFidelity !== 'render_grid') warn('terminal_fidelity is ' + JSON.stringify(host.terminalFidelity) + ', the clients only draw render grids');
  for (const cap of [CAP_REPLAY, CAP_RENDER_GRID]) {
    if (!caps.includes(cap)) fail('capability ' + cap + ' is missing: the clients cannot fetch a terminal');
  }
  if (caps.includes(CAP_SCREEN_ANCHOR)) ok('screen anchor available: terminals are fetched from the live screen');
  else info('no screen anchor capability: terminals mirror the Mac scroll position');
  // The local socket's status has no app version (only the official channel's does).
  if (raw && typeof raw.mac_app_version !== 'string') info('no mac_app_version on this socket');
}

function checkWorkspaces(result) {
  const dec = P.decodeWorkspaceList(result);
  const raw = result && typeof result === 'object' ? result : {};
  const rawList = Array.isArray(raw.workspaces) ? raw.workspaces : [];
  info('workspace list: ' + dec.workspaces.length + ' decoded of ' + rawList.length + ' raw' + (rawList.length !== dec.workspaces.length ? ' (some had no id)' : ''));
  if (dec.workspaces.length === 0) warn('no workspaces: nothing to open');
  const known = ['id', 'title', 'current_directory', 'is_selected', 'is_pinned', 'has_unread', 'unread_count', 'last_activity_at', 'preview', 'preview_at', 'terminals', 'surfaces', 'simulators', 'window_id', 'description', 'description_truncated', 'custom_color', 'group_id'];
  const unknown = new Set();
  let selected = 0, pinned = 0, unread = 0, withTerminals = 0, noTerminal = [];
  let badTime = 0, latest = 0, surfacesSeen = 0;
  for (const w of rawList) {
    for (const k of keysNotIn(w, known)) unknown.add(k);
    if (typeof w.id !== 'string' || w.id === '') fail('a workspace has no string id');
    if (typeof w.title !== 'string') fail('workspace title is ' + typeOf(w.title) + ' (' + show(w.title, 40) + ')');
    if (typeof w.is_selected !== 'boolean') warn('is_selected is ' + typeOf(w.is_selected));
    if (w.is_selected === true) selected++;
    if (w.is_pinned === true) pinned++;
    if (w.has_unread === true) unread++;
    if (typeof w.last_activity_at !== 'number') badTime++; else latest = Math.max(latest, w.last_activity_at);
    if (typeof w.preview !== 'string' && w.preview !== undefined && w.preview !== null) fail('preview is ' + typeOf(w.preview) + ', the clients expect a string');
    const terms = Array.isArray(w.terminals) ? w.terminals : [];
    surfacesSeen += Array.isArray(w.surfaces) ? w.surfaces.length : 0;
    for (const t of terms) {
      if (typeof t.title !== 'string') warn('a terminal title is ' + typeOf(t.title));
      for (const k of keysNotIn(t, ['surface_id', 'title', 'is_focused'])) unknown.add('terminal.' + k);
    }
    for (const s of (Array.isArray(w.surfaces) ? w.surfaces : [])) {
      for (const k of keysNotIn(s, ['surface_id', 'kind', 'title', 'is_focused', 'file_path'])) unknown.add('surface.' + k);
    }
  }
  // Cross-check the two id spellings a real cmux uses: terminals[].id and surfaces[].surface_id.
  const list2 = P.decodeWorkspaceList(result);
  const surfaceIds = new Set();
  for (const w of rawList) for (const s of (Array.isArray(w.surfaces) ? w.surfaces : [])) if (s && s.kind === 'terminal' && typeof s.surface_id === 'string') surfaceIds.add(s.surface_id);
  let mismatched = 0;
  for (const w of list2.workspaces) {
    if (w.terminals.length) withTerminals++; else noTerminal.push(w.title || w.id);
    for (const t of w.terminals) if (!surfaceIds.has(t.surfaceId)) mismatched++;
  }
  if (surfaceIds.size && mismatched) fail(mismatched + ' terminal ids from terminals[] are not in surfaces[]');
  checkGroups(raw, rawList, list2);
  if (rawList.length && !withTerminals) fail('no workspace exposes a terminal: terminals[] ids are not where the decoder looks');
  if (unknown.size) info('fields the decoders do not read yet: ' + Array.from(unknown).sort().join(', '));
  if (badTime) fail(badTime + ' workspaces carry a non-numeric last_activity_at');
  if (latest >= 1e12) fail('last_activity_at is in milliseconds (' + latest + '); the clients format it as seconds');
  else if (latest > 0) ok('last_activity_at is in seconds (latest ' + new Date(latest * 1000).toISOString() + ')');
  info('selected: ' + selected + ', pinned: ' + pinned + ', unread: ' + unread + ', with terminals: ' + withTerminals + '/' + rawList.length + ', surfaces: ' + surfacesSeen);
  if (noTerminal.length) info('no terminals in: ' + noTerminal.slice(0, 5).join(' | ') + (noTerminal.length > 5 ? ' …' : ''));
  if (!dec.hostStatus) info('workspace.list carries no host_status (the local socket never does; hello has it)');
  else if (raw.host_status && typeof raw.host_status.workspace_count === 'number' && raw.host_status.workspace_count !== rawList.length) {
    info('host_status.workspace_count=' + raw.host_status.workspace_count + ' vs ' + rawList.length + ' listed');
  }
  return dec;
}

/**
 * groups[] against the workspaces it was sent with. The clients' grouped list
 * rests on these relations (cmux v0.65.2.2, WorkspacesModel+GroupInvariants):
 * a group's anchor is a listed workspace, every member id resolves, and an
 * empty group's anchor id is only a placeholder equal to the group id.
 */
function checkGroups(raw, rawList, dec) {
  const rawGroups = Array.isArray(raw.groups) ? raw.groups : [];
  if (!rawGroups.length) {
    info('no groups on this Mac');
    return;
  }
  const known = ['id', 'name', 'is_collapsed', 'is_pinned', 'icon_symbol', 'is_empty', 'anchor_workspace_id', 'member_workspace_ids',
    'anchor_workspace_provenance', 'anchor_workspace_is_generated', 'external_id', 'idempotency_key'];
  const byId = new Map(rawList.filter((w) => w && typeof w.id === 'string').map((w) => [w.id, w]));
  let empty = 0, collapsed = 0, pinned = 0, anchors = 0;
  for (let i = 0; i < rawGroups.length; i++) {
    const g = rawGroups[i] || {};
    const tag = 'group ' + JSON.stringify(typeof g.name === 'string' ? g.name : g.id);
    for (const k of keysNotIn(g, known)) info('group field the decoders do not read yet: ' + k);
    if (typeof g.id !== 'string' || g.id === '') fail(tag + ' has no string id');
    for (const k of ['is_collapsed', 'is_pinned', 'is_empty']) if (typeof g[k] !== 'boolean') warn(tag + ': ' + k + ' is ' + typeOf(g[k]));
    const members = Array.isArray(g.member_workspace_ids) ? g.member_workspace_ids : [];
    const anchor = typeof g.anchor_workspace_id === 'string' ? g.anchor_workspace_id : '';
    if (g.is_empty === true) {
      empty++;
      if (anchor !== g.id) warn(tag + ' is empty but its anchor id is not the placeholder (the group id): ' + show(anchor, 40));
      if (members.length) fail(tag + ' is empty yet lists ' + members.length + ' members');
      continue;
    }
    if (g.is_collapsed === true) collapsed++;
    if (g.is_pinned === true) pinned++;
    if (!byId.has(anchor)) fail(tag + ': the anchor ' + show(anchor, 40) + ' is not in the workspace list, so its header could not be opened');
    else anchors++;
    const missing = members.filter((id) => !byId.has(id));
    if (missing.length) fail(tag + ': ' + missing.length + ' member id(s) are not in the workspace list: ' + missing.slice(0, 3).map((id) => show(id, 24)).join(', '));
    // Every member row names this group back, and the anchor leads the list.
    const strays = members.filter((id) => byId.has(id) && byId.get(id).group_id !== g.id);
    if (strays.length) warn(tag + ': ' + strays.length + ' member(s) carry another group_id: ' + strays.slice(0, 3).map((id) => show(byId.get(id).title || id, 24)).join(', '));
    if (members.length && anchor && members[0] !== anchor) warn(tag + ': the anchor is not first in member_workspace_ids (the clients handle it)');
  }
  if (dec.groups.length) ok('groups: ' + dec.groups.map((g) => g.name + (g.isEmpty ? ' (empty)' : '') + (g.isCollapsed ? ' [collapsed]' : '') + (g.isPinned ? ' [pinned]' : '')).join(' | '));
  info('groups: ' + rawGroups.length + ' (' + empty + ' empty, ' + collapsed + ' collapsed, ' + pinned + ' pinned), ' + anchors + ' anchors resolve');
  // The grouped list as both clients draw it, with no local decisions made.
  const sections = P.projectWorkspaceSections(dec.workspaces, dec.groups, new Map());
  const heads = sections.filter((s) => s.kind === P.SECTION_GROUP).length;
  ok('grouped list: ' + heads + ' header(s), ' + (sections.length - heads) + ' row(s), ' + sections.filter((s) => s.kind === P.SECTION_WORKSPACE && s.showDirectory).length + ' row(s) showing a directory');
}

function checkReplay(surfaceId, title, anchor, res, model) {
  const tag = 'replay ' + JSON.stringify(title || surfaceId);
  if (!res.frame.ok) {
    const e = res.frame.error || {};
    fail(tag + ': ' + e.code + ' ' + show(e.message || '', 100));
    return null;
  }
  const grid = P.decodeReplay(res.frame.result);
  if (!grid) { fail(tag + ': the result carries no usable render_grid'); return null; }
  const rg = (res.frame.result && res.frame.result.render_grid) || {};
  const top = res.frame.result || {};
  const extra = keysNotIn(top, ['surface_id', 'render_grid', 'columns', 'rows', 'seq', 'host_elapsed_ms', 'size_state', 'self_participant_id', 'data_b64', 'snapshot_data_b64']);
  let overflow = 0, badPos = 0, wide = 0, examples = [];
  const styleIds = new Set(grid.styles.map((s) => s.id));
  const missingStyles = new Set();
  let end = 0;
  for (const s of grid.rowSpans) {
    const w = P.spanWidth(s.text);
    if (w !== s.text.length) wide++;
    if (s.row < 0 || s.row >= grid.rows || s.column < 0 || s.column >= grid.columns) badPos++;
    end = s.column + w;
    if (end > grid.columns) {
      overflow++;
      if (examples.length < 3) examples.push('row ' + s.row + ' col ' + s.column + ' width ' + w + ' ' + show(s.text, 40));
    }
    if (!styleIds.has(s.styleId)) missingStyles.add(s.styleId);
  }
  if (badPos) fail(tag + ': ' + badPos + ' spans lie outside the ' + grid.columns + 'x' + grid.rows + ' grid');
  if (overflow) fail(tag + ': ' + overflow + ' spans run past the last column (width table disagrees with cmux): ' + examples.join('; '));
  else ok(tag + ': ' + grid.columns + 'x' + grid.rows + ', ' + grid.rowSpans.length + ' spans, ' + grid.styles.length + ' styles, ' + wide + ' with wide chars, all inside the grid');
  if (missingStyles.size) warn(tag + ': spans use style ids that the frame does not define: ' + Array.from(missingStyles).join(', '));
  if (!grid.full) warn(tag + ': not a full frame (the local interface was expected to send full frames only)');
  if (grid.anchor !== anchor) info(tag + ': anchor ' + JSON.stringify(grid.anchor) + ' (asked for ' + anchor + ')');
  if (grid.cursor && (grid.cursor.row >= grid.rows || grid.cursor.column > grid.columns)) warn(tag + ': cursor outside the grid');
  if (!grid.renderEpoch) warn(tag + ': empty render_epoch');
  if (extra.length) info(tag + ': result fields not read yet: ' + extra.join(', '));
  if (top.size_state && typeof top.size_state === 'object') {
    const ss = top.size_state;
    info(tag + ': size_state ' + JSON.stringify({ policy: ss.policy, columns: ss.columns, rows: ss.rows, participants: Array.isArray(ss.participants) ? ss.participants.length : undefined }));
  }
  if (top.self_participant_id != null) warn(tag + ': self_participant_id is set (' + JSON.stringify(top.self_participant_id) + ') although no client_id was sent');
  const applied = model.apply(grid);
  if (applied === P.ApplyResult.NEEDS_FULL) fail(tag + ': GridModel cannot place a full frame');
  info(tag + ': ' + res.bytes + ' bytes in ' + res.ms + ' ms, revision ' + grid.renderRevision + ', history ' + grid.historyRows + ' rows, active screen ' + grid.activeScreen + ' -> ' + applyName(applied));
  return grid;
}

function applyName(value) {
  return Object.keys(P.ApplyResult).find((k) => P.ApplyResult[k] === value) || String(value);
}

function checkFeed(result) {
  const dec = P.decodeFeedList(result);
  const items = (result && Array.isArray(result.items)) ? result.items : [];
  const kinds = {};
  let dropped = 0;
  for (const it of items) {
    kinds[it.kind] = (kinds[it.kind] || 0) + 1;
    if (ACTIONABLE_KINDS.includes(it.kind) && (typeof it.request_id !== 'string' || it.request_id === '')) dropped++;
  }
  ok('feed: ' + dec.length + ' pending items' + (dec.length ? ' (' + dec.map((i) => i.kind + ' ' + i.toolName + (i.questions.length ? ' q=' + i.questions.length : '')).join('; ') + ')' : '') + '; raw kinds: ' + JSON.stringify(kinds));
  if (dropped) fail(dropped + ' actionable feed items have no request_id and would be dropped');
  const unknown = new Set();
  for (const it of items) {
    for (const k of keysNotIn(it, ['id', 'kind', 'status', 'title', 'request_id', 'tool_name', 'tool_input', 'workspace_id', 'surface_id', 'workspace_title', 'surface_title', 'questions', 'question_prompt', 'question_multi_select', 'default_mode', 'plan_summary', 'created_at'])) unknown.add(k);
  }
  if (unknown.size) info('feed item fields not read yet: ' + Array.from(unknown).sort().join(', '));
  return dec;
}

function checkEvents(frames) {
  const byType = {};
  const byName = {};
  let seq = -1, nonMonotonic = 0, undecoded = 0, last = -1;
  for (const f of frames) {
    const t = typeof f.type === 'string' ? f.type : '(none)';
    byType[t] = (byType[t] || 0) + 1;
    if (t !== 'event') continue;
    const ev = P.decodeEvent(f);
    if (!ev) { undecoded++; continue; }
    const key = ev.category + '.' + ev.name;
    byName[key] = (byName[key] || 0) + 1;
    if (ev.seq <= seq) nonMonotonic++; else seq = ev.seq;
    last = ev.seq;
  }
  info('events in the window: ' + JSON.stringify(byType) + (Object.keys(byName).length ? '; ' + JSON.stringify(byName) : ''));
  if (frames.some((f) => f.type === 'ack')) ok('the gateway forwards the stream ack');
  if (undecoded) fail(undecoded + ' event frames failed to decode');
  if (nonMonotonic) warn(nonMonotonic + ' events arrived out of seq order');
  if (last >= 0) info('last event seq ' + last);
}

// ---------------------------------------------------------------- main

async function main() {
  const url = 'ws://' + (HOST.includes(':') ? '[' + HOST + ']' : HOST) + ':' + PORT + '/ws?token=' + encodeURIComponent(TOKEN);
  console.log('probing ' + url.replace(TOKEN, '…') + ' (read-only)');
  const phone = new Phone(url);
  const broadcasts = [];
  const capture = { meta: { at: new Date().toISOString(), host: HOST, port: PORT }, frames: {} };
  const t0 = Date.now();
  const hello = await phone.open();
  info('hello after ' + (Date.now() - t0) + ' ms');
  const helloRes = checkHello(hello);
  capture.frames.hello = hello;

  const ping = await phone.send('gateway.ping');
  if (ping.frame.ok) ok('gateway.ping ' + ping.ms + ' ms'); else fail('gateway.ping failed: ' + JSON.stringify(ping.frame.error));
  const status = await phone.send('gateway.status');
  if (!status.frame.ok) fail('gateway.status failed: ' + JSON.stringify(status.frame.error));
  capture.frames.gateway_status = status.frame;

  const hostRes = await phone.send('mobile.host.status');
  if (!hostRes.frame.ok) fail('mobile.host.status failed: ' + JSON.stringify(hostRes.frame.error));
  else checkHostStatus(P.decodeHostStatus(hostRes.frame.result), hostRes.frame.result, 'mobile.host.status');
  capture.frames.host_status = hostRes.frame.result;
  if (helloRes && helloRes.host) {
    const a = helloRes.host.capabilities, b = (P.decodeHostStatus(hostRes.frame.result) || { capabilities: [] }).capabilities;
    const diff = a.filter((c) => !b.includes(c)).concat(b.filter((c) => !a.includes(c)));
    if (diff.length) warn('capabilities differ between hello and host.status: ' + diff.join(', '));
  }

  const listRes = await phone.send('mobile.workspace.list');
  if (!listRes.frame.ok) {
    fail('mobile.workspace.list failed: ' + JSON.stringify(listRes.frame.error));
  } else {
    ok('mobile.workspace.list ' + listRes.ms + ' ms, ' + listRes.bytes + ' bytes');
    const list = checkWorkspaces(listRes.frame.result);
    capture.frames.workspace_list = listRes.frame.result;
    const caps = (P.decodeHostStatus(hostRes.frame.result) || { capabilities: [] }).capabilities;
    const anchor = caps.includes(CAP_SCREEN_ANCHOR) ? 'screen' : 'viewport';
    // The selected workspace first: that is the one a careful phone may open.
    const ordered = list.workspaces.slice().sort((a, b) => Number(b.isSelected) - Number(a.isSelected));
    const targets = [];
    for (const w of ordered) {
      if (w.terminals.length) targets.push({ ws: w, surfaceId: w.terminals[0].surfaceId });
    }
    const limit = Number.isFinite(args.replays) && args.replays > 0 ? args.replays : MAX_REPLAYS;
    const chosen = targets.slice(0, limit);
    if (targets.length > chosen.length) info('replaying ' + chosen.length + ' of ' + targets.length + ' terminals');
    capture.frames.replays = [];
    const times = [];
    for (const t of chosen) {
      const model = new P.GridModel();
      // Like the clients: the live screen only. One unlimited fetch below shows what the limit saves.
      const first = await phone.send('mobile.terminal.replay', { surface_id: t.surfaceId, anchor, max_scrollback_rows: 0 });
      times.push(first.ms);
      const grid = checkReplay(t.surfaceId, t.ws.title, anchor, first, model);
      capture.frames.replays.push({ surface_id: t.surfaceId, title: t.ws.title, anchor, params: { max_scrollback_rows: 0 }, result: first.frame.result, error: first.frame.error });
      if (grid && !capture.frames.replayUnlimited) {
        // The same fetch without the limit: cmux then sends the terminal's whole
        // scrollback, which the clients do not draw.
        const full = await phone.send('mobile.terminal.replay', { surface_id: t.surfaceId, anchor });
        const ug = full.frame.ok ? P.decodeReplay(full.frame.result) : null;
        const fullMs = full.frame.result && full.frame.result.host_elapsed_ms;
        capture.frames.replayUnlimited = { bytes: full.bytes, host_elapsed_ms: fullMs, scrollback_rows: ug ? ug.scrollbackRows : null };
        if (ug) ok('without max_scrollback_rows the same fetch is ' + full.bytes + ' bytes in ' + full.ms + ' ms with ' + ug.scrollbackRows + ' history rows (Mac capture ' + fullMs + ' ms vs ' + first.frame.result.host_elapsed_ms + ' ms)');
        else warn('unlimited replay gave no grid: ' + JSON.stringify(full.frame.error || full.frame.result).slice(0, 200));
      }
      if (grid && args.scrollback > 0 && !capture.frames.replayScrollback) {
        // --scrollback N: the newest N history rows above the live screen, the
        // read a "look back" makes. Kept whole in the capture, as a replay, so
        // the native decoders run over a real scrollback_spans too.
        const hist = await phone.send('mobile.terminal.replay', { surface_id: t.surfaceId, anchor, max_scrollback_rows: args.scrollback });
        const hg = hist.frame.ok ? P.decodeReplay(hist.frame.result) : null;
        const raw = hist.frame.ok ? hist.frame.result.render_grid : null;
        const spans = raw && Array.isArray(raw.scrollback_spans) ? raw.scrollback_spans : null;
        capture.frames.replayScrollback = { surface_id: t.surfaceId, title: t.ws.title, rows_asked: args.scrollback, bytes: hist.bytes, ms: hist.ms };
        if (hg && spans && spans.length > 0) {
          capture.frames.replays.push({ surface_id: t.surfaceId, title: t.ws.title + ' (scrollback)', anchor, params: { max_scrollback_rows: args.scrollback }, result: hist.frame.result, error: hist.frame.error });
          const firstRow = spans[0].row;
          const lastRow = spans[spans.length - 1].row;
          ok('scrollback: newest ' + args.scrollback + ' rows of ' + JSON.stringify(t.ws.title) + ' are ' + hist.bytes + ' bytes in ' + hist.ms + ' ms (Mac capture ' + hist.frame.result.host_elapsed_ms + ' ms): ' + hg.scrollbackRows + ' rows, ' + spans.length + ' spans, span rows ' + firstRow + '..' + lastRow + ', anchor ' + JSON.stringify(raw.anchor) + ', history_rows ' + hg.historyRows);
        } else {
          warn('scrollback fetch gave no scrollback_spans (a terminal with no history, or cmux sent none): ' + JSON.stringify(hist.frame.error || { scrollback_rows: hg ? hg.scrollbackRows : null }).slice(0, 200));
        }
      }
      if (grid) {
        // Fetching the same surface twice in a row: the content decides whether anything moved.
        const again = await phone.send('mobile.terminal.replay', { surface_id: t.surfaceId, anchor, max_scrollback_rows: 0 });
        const grid2 = again.frame.ok ? P.decodeReplay(again.frame.result) : null;
        if (!grid2) warn('second replay of ' + JSON.stringify(t.ws.title) + ' gave no grid');
        else {
          const second = model.apply(grid2);
          if (second === P.ApplyResult.NEEDS_FULL) fail('second replay of ' + JSON.stringify(t.ws.title) + ' cannot be placed');
          else info('second replay of ' + JSON.stringify(t.ws.title) + ' -> ' + applyName(second) + (second === P.ApplyResult.UNCHANGED ? ' (revision ' + grid2.renderRevision + ')' : ' (revision moved to ' + grid2.renderRevision + ')'));
        }
      }
    }
    if (times.length) info('replay latency: min ' + Math.min(...times) + ' ms, max ' + Math.max(...times) + ' ms');
  }

  const feedRes = await phone.send('feed.list');
  if (!feedRes.frame.ok) {
    const code = (feedRes.frame.error || {}).code;
    if (code === 'method_not_found') fail('feed.list is not available on this cmux: approvals cannot work');
    else fail('feed.list failed: ' + JSON.stringify(feedRes.frame.error));
  } else {
    capture.frames.feed_list = feedRes.frame.result;
    checkFeed(feedRes.frame.result);
  }

  // What does cmux call an unknown method? The clients special-case the code.
  const unknownRes = await phone.send(UNKNOWN_METHOD_PROBE);
  if (unknownRes.frame.ok) warn(UNKNOWN_METHOD_PROBE + ' was accepted');
  else {
    const code = (unknownRes.frame.error || {}).code;
    if (code === 'method_not_found') ok('unknown methods answer method_not_found');
    else warn('unknown methods answer ' + JSON.stringify(code) + ' (the clients look for method_not_found)');
  }

  if (args.seconds > 0) {
    phone.onBroadcast = (rec, bytes) => { broadcasts.push(rec); };
    console.log('listening for ' + args.seconds + ' s…');
    await new Promise((resolve) => setTimeout(resolve, args.seconds * 1000));
    phone.onBroadcast = null;
    capture.frames.events = broadcasts;
    checkEvents(broadcasts);
    const ups = broadcasts.filter((f) => f.type === 'gateway' && f.event === 'upstream_state');
    if (ups.length) warn('the gateway link to cmux changed ' + ups.length + ' time(s) during the window');
  }

  if (args.capture) {
    fs.mkdirSync(path.dirname(path.resolve(args.capture)), { recursive: true });
    fs.writeFileSync(args.capture, JSON.stringify(capture));
    info('capture written to ' + path.resolve(args.capture) + ' (' + Math.round(fs.statSync(args.capture).size / 1024) + ' KB, contains real terminal text)');
  }
  phone.close();

  let fails = 0, warns = 0;
  for (const f of findings) {
    if (f.level === 'FAIL') fails++; else if (f.level === 'WARN') warns++;
    console.log('  ' + f.level.padEnd(4) + ' ' + f.msg);
  }
  console.log('\n' + (fails ? fails + ' problem(s)' : 'no problems') + ', ' + warns + ' warning(s)');
  process.exitCode = fails ? 1 : 0;
  // The socket may take a moment to finish closing; do not linger on its account.
  setTimeout(() => process.exit(process.exitCode || 0), 1500).unref();
}

main().catch((e) => {
  console.error('probe failed: ' + (e && e.message ? e.message : e));
  process.exit(1);
});
