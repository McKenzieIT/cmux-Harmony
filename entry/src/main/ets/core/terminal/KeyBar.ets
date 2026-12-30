/**
 * The terminal's key bar: which keys exist, the bytes each sends, and the
 * sticky modifiers. Pure logic, so it is unit-tested like the rest of core.
 *
 * The keys and their bytes follow the official iOS client's accessory bar
 * (cmux v0.65.2.2, TerminalInputAccessoryAction.output and
 * TerminalKeyEncoder), so a key here sends what the same key sends there.
 */
export interface KeyDef {
  /** Stable id, kept in the user's layout; never shown. */
  id: string;
  /** What the button says. */
  label: string;
  /** The bytes sent when tapped, '' for modifiers and the paste key. */
  seq: string;
}

/** A modifier that can be armed for the next key. */
export enum KeyModifier {
  None = '',
  Control = 'control',
  Alternate = 'alternate',
  Command = 'command',
  Shift = 'shift'
}

/**
 * One entry of the saved key layout: the key and whether it is on the bar.
 * A key the layout does not mention is on the bar when it is in the default
 * set (see defaultLayout).
 */
export interface KeyLayoutEntry {
  id: string;
  shown: boolean;
}

/** How long after a tap a second tap on the same modifier makes it sticky. */
export const STICKY_INTERVAL_MS: number = 400;

/** The modifiers' button labels, as the official app titles them for a Mac. */
export const MODIFIER_LABELS: string[] = ['⌃', '⌥', '⌘', '⇧'];

/** Every key the bar can show, in the official app's default order. */
export const KEY_DEFS: KeyDef[] = [
  { id: 'control', label: '⌃', seq: '' },
  { id: 'alternate', label: '⌥', seq: '' },
  { id: 'command', label: '⌘', seq: '' },
  { id: 'shift', label: '⇧', seq: '' },
  { id: 'paste', label: '贴', seq: '' },
  { id: 'tab', label: 'Tab', seq: '\t' },
  { id: 'escape', label: 'Esc', seq: '\u001b' },
  { id: 'return', label: '⏎', seq: '\r' },
  { id: 'ctrlC', label: '^C', seq: '\u0003' },
  { id: 'ctrlD', label: '^D', seq: '\u0004' },
  { id: 'ctrlL', label: '清', seq: '\u000c' },
  { id: 'up', label: '↑', seq: '\u001b[A' },
  { id: 'down', label: '↓', seq: '\u001b[B' },
  { id: 'left', label: '←', seq: '\u001b[D' },
  { id: 'right', label: '→', seq: '\u001b[C' },
  { id: 'home', label: 'Home', seq: '\u001b[H' },
  { id: 'end', label: 'End', seq: '\u001b[F' },
  { id: 'pageUp', label: 'PgUp', seq: '\u001b[5~' },
  { id: 'pageDown', label: 'PgDn', seq: '\u001b[6~' },
  { id: 'ctrlZ', label: '^Z', seq: '\u001a' },
  { id: 'tilde', label: '~', seq: '~' },
  { id: 'pipe', label: '|', seq: '|' },
  { id: 'dollar', label: '$', seq: '$' },
  { id: 'slash', label: '/', seq: '/' },
  { id: 'at', label: '@', seq: '@' },
  { id: 'del', label: 'Del', seq: '\u001b[3~' }
];

/**
 * The keys shown by default: the official app's leading modifiers and paste,
 * then the keys a phone user reaches for most. The rest are available in the
 * key settings; the user's choice is kept by id.
 */
export const DEFAULT_KEY_IDS: string[] = [
  'control', 'alternate', 'command', 'shift', 'paste',
  'tab', 'escape', 'return', 'ctrlC', 'ctrlD',
  'up', 'down', 'left', 'right', 'home', 'end', 'pageUp', 'pageDown',
  'tilde', 'pipe', 'dollar', 'slash', 'at'
];

/**
 * The bar's layout on a fresh install: the official app's default bar — the
 * leading modifiers and paste, then the keys a phone user reaches for most.
 */
export function defaultLayout(): KeyLayoutEntry[] {
  const out: KeyLayoutEntry[] = [];
  for (const id of DEFAULT_KEY_IDS) {
    out.push({ id: id, shown: true });
  }
  for (const k of KEY_DEFS) {
    if (!DEFAULT_KEY_IDS.includes(k.id)) {
      out.push({ id: k.id, shown: false });
    }
  }
  return out;
}

/**
 * The saved layout made whole, as the official app's TerminalAccessoryLayoutReducer
 * does: the saved entries keep their order and shown flag; ids that name no key
 * are dropped; a key the layout never mentions (added by an update) follows at
 * the end, shown when it is in the default bar. The result lists every key once.
 * Pure, so it is unit-tested.
 */
export function resolveLayout(saved: KeyLayoutEntry[]): KeyLayoutEntry[] {
  const out: KeyLayoutEntry[] = [];
  for (const e of saved) {
    if (keyDef(e.id) !== null && !hasKey(out, e.id)) {
      out.push({ id: e.id, shown: e.shown });
    }
  }
  for (const k of KEY_DEFS) {
    if (!hasKey(out, k.id)) {
      out.push({ id: k.id, shown: DEFAULT_KEY_IDS.includes(k.id) });
    }
  }
  return out;
}

/** The keys on the bar, in order: the shown ones of a whole layout. */
export function shownKeys(layout: KeyLayoutEntry[]): KeyDef[] {
  const out: KeyDef[] = [];
  for (const e of resolveLayout(layout)) {
    if (e.shown) {
      const def = keyDef(e.id);
      if (def !== null) {
        out.push(def);
      }
    }
  }
  return out;
}

/** The key with this id, or null. */
export function keyDef(id: string): KeyDef | null {
  for (const k of KEY_DEFS) {
    if (k.id === id) {
      return k;
    }
  }
  return null;
}

/**
 * The name the settings sheet gives a key: fuller than the bar's label, as
 * the official app's settingsDisplayName ("Control", "Page Up"). Returns the
 * name of a string resource; the bar's own label is not shown there.
 */
export function keyName(id: string): string {
  const names: string[] = [
    'terminal_key_control', 'terminal_key_alt', 'terminal_key_command', 'terminal_key_shift',
    'terminal_clip_paste', 'terminal_key_tab', 'terminal_key_esc', 'terminal_key_return',
    'terminal_key_ctrl_c', 'terminal_key_ctrl_d', 'terminal_key_clear', 'terminal_key_up',
    'terminal_key_down', 'terminal_key_left', 'terminal_key_right', 'terminal_key_home',
    'terminal_key_end', 'terminal_key_pgup', 'terminal_key_pgdn', 'terminal_key_ctrl_z',
    'terminal_key_tilde', 'terminal_key_pipe', 'terminal_key_dollar', 'terminal_key_slash',
    'terminal_key_at', 'terminal_key_del'
  ];
  const at = KEY_DEFS.findIndex((k: KeyDef): boolean => k.id === id);
  return at >= 0 && at < names.length ? names[at] : id;
}

function hasKey(keys: KeyLayoutEntry[] | KeyDef[], id: string): boolean {
  for (const k of keys) {
    if (k.id === id) {
      return true;
    }
  }
  return false;
}

/** True for the four modifiers. */
export function isModifier(id: string): boolean {
  return id === 'control' || id === 'alternate' || id === 'command' || id === 'shift';
}

/**
 * The sticky modifiers, as the official app's TerminalInputModifierState: at
 * most one is armed at a time; a tap arms it for the next key; a second tap
 * within STICKY_INTERVAL_MS makes it sticky; tapping a sticky one turns it
 * off. The caller supplies the time, so no timers are needed to test it.
 */
export class ModifierState {
  private armed: KeyModifier = KeyModifier.None;
  private sticky: boolean = false;
  private lastTapAt: number = -1;

  /** The modifier that will apply to the next key, or None. */
  get current(): KeyModifier {
    return this.armed;
  }

  /** True when the modifier stays armed across keys. */
  isSticky(): boolean {
    return this.armed !== KeyModifier.None && this.sticky;
  }

  isArmed(m: KeyModifier): boolean {
    return this.armed === m;
  }

  /** Turns every modifier off (a new terminal, a lost connection). */
  clear(): void {
    this.armed = KeyModifier.None;
    this.sticky = false;
    this.lastTapAt = -1;
  }

  /** A tap on a modifier button at time now. */
  tap(id: string, now: number): void {
    const m = modifierOf(id);
    if (m === KeyModifier.None) {
      return;
    }
    if (this.armed === m && this.sticky) {
      this.clear();
      return;
    }
    if (this.armed === m && !this.sticky && this.lastTapAt >= 0 && now - this.lastTapAt < STICKY_INTERVAL_MS) {
      this.sticky = true;
      this.lastTapAt = -1;
      return;
    }
    const wasArmed = this.armed === m;
    this.clear();
    if (!wasArmed) {
      this.armed = m;
      this.lastTapAt = now;
    }
  }

  /** After a key went out with the modifier: a one-shot is spent, a sticky one stays. */
  consume(): void {
    if (this.armed !== KeyModifier.None && !this.sticky) {
      this.clear();
    }
  }
}

function modifierOf(id: string): KeyModifier {
  switch (id) {
    case 'control':
      return KeyModifier.Control;
    case 'alternate':
      return KeyModifier.Alternate;
    case 'command':
      return KeyModifier.Command;
    case 'shift':
      return KeyModifier.Shift;
    default:
      return KeyModifier.None;
  }
}

/** Whether text is one ASCII character (what a modifier can be applied to). */
function isAsciiChar(text: string): boolean {
  return text.length === 1 && text.charCodeAt(0) < 0x80;
}

/**
 * The bytes for a key with the armed modifier, following TerminalKeyEncoder:
 * Ctrl+letter is the letter's control byte; Alt prefixes ESC (so Alt+left and
 * Alt+right move by words); Command maps a letter to the readline shortcut
 * the Mac's terminal knows (⌘A to the start of the line, ⌘E to the end, ⌘K
 * and ⌘U to cut, ⌘W to delete a word); Shift only changes Tab and Backspace.
 * Returns '' when the combination has no encoding, and the caller sends the
 * plain key instead.
 */
export function encodeKey(mod: KeyModifier, seq: string): string {
  if (mod === KeyModifier.None) {
    return seq;
  }
  if (mod === KeyModifier.Control) {
    return controlBytes(seq);
  }
  if (mod === KeyModifier.Alternate) {
    if (seq === '\u001b[D') {
      // Alt+left: back a word
      return '\u001bb';
    }
    if (seq === '\u001b[C') {
      // Alt+right: forward a word
      return '\u001bf';
    }
    if (seq === '\u007f') {
      // Alt+backspace: delete a word
      return '\u001b\u007f';
    }
    if (isAsciiChar(seq)) {
      return '\u001b' + seq;
    }
    return '';
  }
  if (mod === KeyModifier.Command) {
    return commandBytes(seq);
  }
  if (mod === KeyModifier.Shift) {
    if (seq === '\t') {
      // Shift+Tab
      return '\u001b[Z';
    }
    return seq;
  }
  return seq;
}

/** Ctrl+key: the control byte for a letter, and the aliases the official app encodes. */
function controlBytes(seq: string): string {
  if (!isAsciiChar(seq)) {
    return '';
  }
  const c = seq.charCodeAt(0);
  if (seq === ' ' || seq === '2') {
    return '\u0000';
  }
  if (seq === '3') {
    return '\u001b';
  }
  if (seq === '4') {
    return '\u001c';
  }
  if (seq === '5') {
    return '\u001d';
  }
  if (seq === '6') {
    return '\u001e';
  }
  if (seq === '7' || seq === '/') {
    return '\u001f';
  }
  if (seq === '?') {
    return '\u007f';
  }
  const upper = seq.toUpperCase().charCodeAt(0);
  if (upper >= 0x40 && upper <= 0x5f) {
    return String.fromCharCode(upper & 0x1f);
  }
  return '';
}

/** ⌘+letter as the readline shortcuts of the Mac's terminal. */
function commandBytes(seq: string): string {
  const shortcuts: string[] = ['a', 'e', 'k', 'u', 'w', 'l', 'c', 'd'];
  const bytes: string[] = ['\u0001', '\u0005', '\u000b', '\u0015', '\u0017', '\u000c', '\u0003', '\u0004'];
  if (!isAsciiChar(seq)) {
    return '';
  }
  const lower = seq.toLowerCase();
  const at = shortcuts.indexOf(lower);
  return at >= 0 ? bytes[at] : '';
}
