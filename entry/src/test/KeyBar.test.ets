import { describe, expect, it } from '@ohos/hypium';
import {
  defaultLayout,
  encodeKey,
  isModifier,
  KeyDef,
  KEY_DEFS,
  KeyLayoutEntry,
  KeyModifier,
  ModifierState,
  resolveLayout,
  shownKeys,
  STICKY_INTERVAL_MS
} from '../main/ets/core/terminal/KeyBar';

/** A tap helper: the clock moves between taps by the given steps. */
function taps(ids: string[], gaps: number[]): ModifierState {
  const state = new ModifierState();
  let now = 1000;
  for (let i = 0; i < ids.length; i++) {
    state.tap(ids[i], now);
    now += gaps[i] ?? 1000;
  }
  return state;
}

export default function keyBarTest() {
  describe('KeyBar', () => {
    it('armsAModifierForOneKeyAndMakesItStickyOnADoubleTap', 0, () => {
      const state = new ModifierState();
      expect(state.current).assertEqual(KeyModifier.None);
      state.tap('control', 1000);
      expect(state.current).assertEqual(KeyModifier.Control);
      expect(state.isSticky()).assertFalse();
      // A key goes out: the one-shot modifier is spent.
      state.consume();
      expect(state.current).assertEqual(KeyModifier.None);

      // Two taps within the window: sticky, and it survives keys.
      state.tap('alternate', 5000);
      state.tap('alternate', 5000 + STICKY_INTERVAL_MS - 1);
      expect(state.isSticky()).assertTrue();
      state.consume();
      expect(state.current).assertEqual(KeyModifier.Alternate);
      // Tapping a sticky modifier turns it off.
      state.tap('alternate', 9000);
      expect(state.current).assertEqual(KeyModifier.None);

      // Two taps just outside the window: off again, not sticky.
      state.tap('shift', 20000);
      state.tap('shift', 20000 + STICKY_INTERVAL_MS);
      expect(state.current).assertEqual(KeyModifier.None);

      // Tapping a different modifier replaces the armed one: only one at a time.
      expect(taps(['control', 'command'], [10]).current).assertEqual(KeyModifier.Command);
      expect(taps(['control', 'command'], [10]).isSticky()).assertFalse();
    });

    it('encodesControlAltAndCommandKeysAsTheOfficialClientDoes', 0, () => {
      // Ctrl+letter: the letter's control byte.
      expect(encodeKey(KeyModifier.Control, 'c')).assertEqual('\u0003');
      expect(encodeKey(KeyModifier.Control, 'A')).assertEqual('\u0001');
      // The aliases TerminalKeyEncoder.controlCharacter encodes.
      expect(encodeKey(KeyModifier.Control, ' ')).assertEqual('\u0000');
      expect(encodeKey(KeyModifier.Control, '2')).assertEqual('\u0000');
      expect(encodeKey(KeyModifier.Control, '?')).assertEqual('\u007f');
      expect(encodeKey(KeyModifier.Control, '/')).assertEqual('\u001f');
      // Alt: ESC + key, and the word-wise arrows and delete.
      expect(encodeKey(KeyModifier.Alternate, 'b')).assertEqual('\u001bb');
      expect(encodeKey(KeyModifier.Alternate, '\u001b[D')).assertEqual('\u001bb');
      expect(encodeKey(KeyModifier.Alternate, '\u001b[C')).assertEqual('\u001bf');
      expect(encodeKey(KeyModifier.Alternate, '\u007f')).assertEqual('\u001b\u007f');
      // Command: readline shortcuts.
      expect(encodeKey(KeyModifier.Command, 'a')).assertEqual('\u0001');
      expect(encodeKey(KeyModifier.Command, 'e')).assertEqual('\u0005');
      expect(encodeKey(KeyModifier.Command, 'k')).assertEqual('\u000b');
      expect(encodeKey(KeyModifier.Command, 'u')).assertEqual('\u0015');
      expect(encodeKey(KeyModifier.Command, 'w')).assertEqual('\u0017');
      expect(encodeKey(KeyModifier.Command, 'x')).assertEqual('');
      // Shift only changes Tab.
      expect(encodeKey(KeyModifier.Shift, '\t')).assertEqual('\u001b[Z');
      expect(encodeKey(KeyModifier.Shift, 'a')).assertEqual('a');
      // No modifier: the key as it is.
      expect(encodeKey(KeyModifier.None, '\u001b[A')).assertEqual('\u001b[A');
    });

    it('sendsWhatTheOfficialKeyBarSendsForItsKeys', 0, () => {
      const byId = (id: string): KeyDef | null => {
        for (const k of KEY_DEFS) {
          if (k.id === id) {
            return k;
          }
        }
        return null;
      };
      const seqOf = (id: string): string => {
        const k = byId(id);
        return k === null ? '?' : k.seq;
      };
      // Bytes from cmux v0.65.2.2 TerminalInputAccessoryAction.output.
      expect(seqOf('home')).assertEqual('\u001b[H');
      expect(seqOf('end')).assertEqual('\u001b[F');
      expect(seqOf('pageUp')).assertEqual('\u001b[5~');
      expect(seqOf('pageDown')).assertEqual('\u001b[6~');
      expect(seqOf('ctrlD')).assertEqual('\u0004');
      expect(seqOf('ctrlZ')).assertEqual('\u001a');
      expect(seqOf('ctrlL')).assertEqual('\u000c');
      expect(seqOf('tilde')).assertEqual('~');
      expect(seqOf('pipe')).assertEqual('|');
      expect(seqOf('dollar')).assertEqual('$');
      expect(seqOf('slash')).assertEqual('/');
      expect(seqOf('at')).assertEqual('@');
      // Modifiers and paste send nothing by themselves.
      expect(seqOf('control')).assertEqual('');
      expect(seqOf('paste')).assertEqual('');
      expect(isModifier('control')).assertTrue();
      expect(isModifier('shift')).assertTrue();
      expect(isModifier('paste')).assertFalse();
      expect(isModifier('up')).assertFalse();
    });

    it('keepsTheSavedOrderAndShownFlagsAndAddsNewKeysAtTheEnd', 0, () => {
      // A fresh install: the default bar, every key listed once.
      const fresh = resolveLayout([]);
      expect(fresh.length).assertEqual(KEY_DEFS.length);
      expect(shownKeys(fresh)[0].id).assertEqual('control');
      expect(shownKeys(fresh)[5].id).assertEqual('tab');
      // A key outside the default set starts hidden and comes out when asked.
      const hidden: KeyLayoutEntry[] = [];
      for (const e of fresh) {
        if (e.id === 'del') {
          hidden.push({ id: e.id, shown: true });
        } else {
          hidden.push(e);
        }
      }
      expect(shownKeys(hidden).length).assertEqual(shownKeys(fresh).length + 1);

      // A saved layout keeps its order and its shown flags; ids that name no
      // key are dropped; a key the layout never mentions follows at the end.
      const saved: KeyLayoutEntry[] = [
        { id: 'up', shown: true }, { id: 'down', shown: true }, { id: 'left', shown: true },
        { id: 'right', shown: false }, { id: 'bogus', shown: true }, { id: 'up', shown: false },
        { id: 'tab', shown: false }
      ];
      const whole = resolveLayout(saved);
      expect(whole[0].id).assertEqual('up');
      expect(whole[1].id).assertEqual('down');
      expect(whole[2].id).assertEqual('left');
      // The second entry for a key is ignored: its first setting stands.
      expect(whole[3].id).assertEqual('right');
      expect(whole[3].shown).assertFalse();
      expect(whole[4].id).assertEqual('tab');
      expect(whole[4].shown).assertFalse();
      expect(whole.length).assertEqual(KEY_DEFS.length);
      const onBar: string[] = [];
      for (const k of shownKeys(whole)) {
        onBar.push(k.id);
      }
      expect(onBar[0]).assertEqual('up');
      expect(onBar.indexOf('right')).assertEqual(-1);
      expect(onBar.indexOf('tab')).assertEqual(-1);
      expect(onBar.indexOf('bogus')).assertEqual(-1);
      // defaultLayout is itself a whole layout, so resolving it changes nothing.
      expect(resolveLayout(defaultLayout()).length).assertEqual(defaultLayout().length);
    });

    it('neverListsTheSameKeyTwice', 0, () => {
      const keys = shownKeys(resolveLayout([{ id: 'tab', shown: true }, { id: 'tab', shown: true }, { id: 'tab', shown: true }]));
      let count = 0;
      for (const k of keys) {
        if (k.id === 'tab') {
          count++;
        }
      }
      expect(count).assertEqual(1);
    });
  });
}
