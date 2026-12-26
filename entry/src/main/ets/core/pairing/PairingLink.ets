export interface PairingInfo {
  host: string;
  port: number;
  token: string;
  name: string;
}

export const PAIR_LINK_PREFIX: string = 'cmux-harmony://pair?';
/** The gateway's tokens are 43-character base64url strings; anything shorter is not one. */
const MIN_TOKEN_LENGTH: number = 16;

/**
 * Parses what the gateway shows: a cmux-harmony://pair?... link (also encoded
 * in the QR code). Anything else yields null. Pure logic, so it is unit-tested
 * without any system library.
 */
export function parsePairingText(text: string): PairingInfo | null {
  const trimmed = text.trim();
  if (!trimmed.startsWith(PAIR_LINK_PREFIX)) {
    return null;
  }
  const params = parseQuery(trimmed.substring(PAIR_LINK_PREFIX.length));
  const version = params.get('v') ?? '';
  if (version !== '1') {
    return null;
  }
  const host = params.get('h') ?? '';
  const port = Number(params.get('p') ?? '0');
  const token = params.get('t') ?? '';
  if (host === '' || !(port > 0) || port > 65535 || token.length < MIN_TOKEN_LENGTH) {
    return null;
  }
  const info: PairingInfo = {
    host: host,
    port: Math.floor(port),
    token: token,
    name: params.get('n') ?? ''
  };
  return info;
}

function parseQuery(query: string): Map<string, string> {
  const out = new Map<string, string>();
  for (const pair of query.split('&')) {
    if (pair.length === 0) {
      continue;
    }
    const eq = pair.indexOf('=');
    const rawKey = eq < 0 ? pair : pair.substring(0, eq);
    const rawValue = eq < 0 ? '' : pair.substring(eq + 1);
    out.set(decodeComponent(rawKey), decodeComponent(rawValue));
  }
  return out;
}

function decodeComponent(raw: string): string {
  try {
    return decodeURIComponent(raw.replace(/\+/g, ' '));
  } catch (e) {
    return raw;
  }
}
