/**
 * Helpers for reading untyped JSON the way ArkTS allows it: a decoded frame
 * arrives as Object, and every field is optional at runtime.
 */
export type JsonRecord = Record<string, Object>;

export function asRecord(value: Object | null | undefined): JsonRecord | null {
  if (value === null || value === undefined) {
    return null;
  }
  if (typeof value !== 'object' || Array.isArray(value)) {
    return null;
  }
  return value as JsonRecord;
}

export function asList(value: Object | null | undefined): Object[] | null {
  if (value === null || value === undefined) {
    return null;
  }
  return Array.isArray(value) ? value as Object[] : null;
}

export function asString(value: Object | null | undefined): string {
  return typeof value === 'string' ? value as string : '';
}

export function asOptString(value: Object | null | undefined): string | null {
  return typeof value === 'string' ? value as string : null;
}

export function asNumber(value: Object | null | undefined): number {
  if (typeof value === 'number') {
    return value as number;
  }
  if (typeof value === 'string') {
    const parsed: number = Number(value as string);
    return Number.isNaN(parsed) ? 0 : parsed;
  }
  return 0;
}

export function asBool(value: Object | null | undefined): boolean {
  return value === true;
}

/** Decodes an array field into records, dropping anything that is not an object. */
export function recordList(value: Object | null | undefined): JsonRecord[] {
  const out: JsonRecord[] = [];
  const items = asList(value);
  if (items === null) {
    return out;
  }
  for (const item of items) {
    const rec = asRecord(item);
    if (rec !== null) {
      out.push(rec);
    }
  }
  return out;
}

/** Decodes an array field of numbers, dropping anything else. */
export function numberList(value: Object | null | undefined): number[] {
  const out: number[] = [];
  const items = asList(value);
  if (items === null) {
    return out;
  }
  for (const item of items) {
    if (typeof item === 'number') {
      out.push(item as number);
    }
  }
  return out;
}

/** Decodes an array field of strings, dropping anything else. */
export function stringList(value: Object | null | undefined): string[] {
  const out: string[] = [];
  const items = asList(value);
  if (items === null) {
    return out;
  }
  for (const item of items) {
    if (typeof item === 'string') {
      out.push(item as string);
    }
  }
  return out;
}
