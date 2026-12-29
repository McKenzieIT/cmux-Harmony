export interface PairingInfo {
  host: string;
  port: number;
  token: string;
  name: string;
  /** A read-only pairing never changes anything on the Mac (link parameter ro=1). */
  readOnly: boolean;
}

interface WebParts {
  host: string;
  port: number;
  fragment: string;
}

export const PAIR_LINK_PREFIX: string = 'cmux-harmony://pair?';
/** The gateway's tokens are 43-character base64url strings; anything shorter is not one. */
const MIN_TOKEN_LENGTH: number = 16;

/**
 * Parses what the gateway shows. The QR code holds the web client's address,
 * http://host:port/#v=1&t=…&n=…, which any phone camera opens; the native app
 * accepts the same link as well as its own cmux-harmony://pair?… form.
 * Anything else yields null. Pure logic, so it is unit-tested without any
 * system library.
 */
export function parsePairingText(text: string): PairingInfo | null {
  const trimmed = text.trim();
  let host = '';
  let port = 0;
  let queryText = '';
  if (trimmed.startsWith(PAIR_LINK_PREFIX)) {
    queryText = trimmed.substring(PAIR_LINK_PREFIX.length);
  } else {
    const web = splitWebUrl(trimmed);
    if (web === null) {
      return null;
    }
    host = web.host;
    port = web.port;
    queryText = web.fragment;
  }
  const params = parseQuery(queryText);
  const version = params.get('v') ?? '';
  if (version !== '1') {
    return null;
  }
  if (host === '') {
    host = params.get('h') ?? '';
    port = Number(params.get('p') ?? '0');
  }
  const token = params.get('t') ?? '';
  if (host === '' || !(port > 0) || port > 65535 || token.length < MIN_TOKEN_LENGTH) {
    return null;
  }
  const info: PairingInfo = {
    host: host,
    port: Math.floor(port),
    token: token,
    name: params.get('n') ?? '',
    readOnly: params.get('ro') === '1'
  };
  return info;
}

/** Splits http(s)://host:port/…#fragment into its parts; null for anything else. */
function splitWebUrl(url: string): WebParts | null {
  const schemeEnd = url.indexOf('://');
  if (schemeEnd < 0) {
    return null;
  }
  const scheme = url.substring(0, schemeEnd);
  if (scheme !== 'http' && scheme !== 'https') {
    return null;
  }
  const rest = url.substring(schemeEnd + 3);
  const hashAt = rest.indexOf('#');
  const fragment = hashAt >= 0 ? rest.substring(hashAt + 1) : '';
  let authority = hashAt >= 0 ? rest.substring(0, hashAt) : rest;
  const slashAt = authority.indexOf('/');
  if (slashAt >= 0) {
    authority = authority.substring(0, slashAt);
  }
  const colon = authority.lastIndexOf(':');
  if (colon < 0) {
    return null;
  }
  let host = authority.substring(0, colon);
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  const port = Number(authority.substring(colon + 1));
  const parts: WebParts = { host: host, port: port, fragment: fragment };
  return parts;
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
