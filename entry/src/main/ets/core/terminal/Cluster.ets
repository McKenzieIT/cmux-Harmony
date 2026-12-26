import { charWidth, isZeroWidthJoiner } from './CharWidth';

/** One grapheme-like cluster positioned on the grid: text, start column, cell width. */
export interface PlacedCluster {
  text: string;
  column: number;
  width: number;
}

/**
 * Splits a span's text into clusters and assigns each a starting column.
 * Combining marks and variation selectors attach to the cluster before them,
 * and a zero-width joiner glues the following base character on as well, so
 * emoji sequences and accented letters are drawn once, in one cell (or two).
 */
export function layoutSpan(text: string, startColumn: number): PlacedCluster[] {
  const out: PlacedCluster[] = [];
  let column = startColumn;
  let current = '';
  let currentStart = 0;
  let currentWidth = 0;
  let joinNext = false;

  const flush = (): void => {
    if (current !== '' && currentWidth > 0) {
      const cluster: PlacedCluster = { text: current, column: currentStart, width: currentWidth };
      out.push(cluster);
    }
    current = '';
    currentWidth = 0;
  };

  for (let i = 0; i < text.length;) {
    const code: number | undefined = text.codePointAt(i);
    if (code === undefined) {
      break;
    }
    const char = String.fromCodePoint(code);
    i += code > 0xFFFF ? 2 : 1;

    if (isZeroWidthJoiner(code)) {
      if (current !== '') {
        current += char;
        joinNext = true;
      }
      continue;
    }
    const width = charWidth(code);
    if (width === 0) {
      if (current !== '') {
        current += char;
      }
      continue;
    }
    if (joinNext && current !== '') {
      current += char;
      joinNext = false;
      continue;
    }
    flush();
    current = char;
    currentStart = column;
    currentWidth = width;
    column += width;
  }
  flush();
  return out;
}

/** Sums the cell widths of every cluster in text. */
export function spanWidth(text: string): number {
  let width = 0;
  for (const c of layoutSpan(text, 0)) {
    width += c.width;
  }
  return width;
}
