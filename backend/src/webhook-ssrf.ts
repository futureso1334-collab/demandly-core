import { lookup as dnsLookup } from 'node:dns/promises';
import { isIP } from 'node:net';
import https from 'node:https';
import type { IncomingHttpHeaders } from 'node:http';

export type ResolvedAddress = { address: string; family: number };
export type Resolver = (hostname: string) => Promise<ResolvedAddress[]>;
const resolveAll: Resolver = async (hostname) => dnsLookup(hostname, { all: true, verbatim: true });

function ipv4Number(address: string): number {
  return address.split('.').reduce((n, part) => ((n * 256) + Number(part)) >>> 0, 0);
}
function inV4(address: string, base: string, bits: number): boolean {
  const mask = bits === 0 ? 0 : (0xffffffff << (32 - bits)) >>> 0;
  return (ipv4Number(address) & mask) === (ipv4Number(base) & mask);
}
function ipv6Words(address: string): number[] {
  let value = address.toLowerCase().split('%')[0];
  if (value.includes('.')) {
    const lastColon = value.lastIndexOf(':');
    const v4 = value.slice(lastColon + 1).split('.').map(Number);
    value = `${value.slice(0, lastColon)}:${((v4[0] << 8) | v4[1]).toString(16)}:${((v4[2] << 8) | v4[3]).toString(16)}`;
  }
  const halves = value.split('::');
  const left = halves[0] ? halves[0].split(':') : [];
  const right = halves.length > 1 && halves[1] ? halves[1].split(':') : [];
  const zeros = 8 - left.length - right.length;
  return [...left.map(x => parseInt(x || '0', 16)), ...Array(Math.max(0, zeros)).fill(0), ...right.map(x => parseInt(x || '0', 16))];
}
function wordsToV4(words: number[]): string | null {
  if (words.length !== 8 || words.slice(0, 5).some(x => x !== 0) || words[5] !== 0xffff) return null;
  return `${words[6] >> 8}.${words[6] & 255}.${words[7] >> 8}.${words[7] & 255}`;
}

/** True unless an address is globally routable unicast. Conservatively rejects special-use ranges. */
export function isPublicWebhookAddress(address: string): boolean {
  const family = isIP(address);
  if (family === 4) {
    const blocked: [string, number][] = [
      ['0.0.0.0', 8], ['10.0.0.0', 8], ['100.64.0.0', 10], ['127.0.0.0', 8],
      ['169.254.0.0', 16], ['172.16.0.0', 12], ['192.0.0.0', 24], ['192.0.2.0', 24],
      ['192.88.99.0', 24], ['192.168.0.0', 16], ['198.18.0.0', 15], ['198.51.100.0', 24],
      ['203.0.113.0', 24], ['224.0.0.0', 4], ['240.0.0.0', 4],
    ];
    return address !== '168.63.129.16' && !blocked.some(([base, bits]) => inV4(address, base, bits));
  }
  if (family !== 6) return false;
  const words = ipv6Words(address);
  if (words.length !== 8) return false;
  const mapped = wordsToV4(words);
  if (mapped) return isPublicWebhookAddress(mapped);
  // Only global-unicast 2000::/3 is accepted. This excludes unspecified, loopback,
  // ULA, link-local, multicast and IPv4-compatible/translated special spaces.
  if ((words[0] & 0xe000) !== 0x2000) return false;
  // Special-purpose/documentation/transition ranges within global-unicast space.
  if (words[0] === 0x2001 && ((words[1] & 0xfe00) === 0 || words[1] === 0xdb8)) return false;
  if (words[0] === 0x2002) return false; // 6to4 can tunnel to private IPv4 destinations.
  if (words[0] === 0x3fff && (words[1] & 0xf000) === 0) return false; // documentation prefix.
  return true;
}

export function parseWebhookUrl(raw: string): URL {
  let url: URL;
  try { url = new URL(raw); } catch { throw new Error('Invalid webhook URL'); }
  if (url.protocol !== 'https:' || url.username || url.password || !url.hostname || url.hash) throw new Error('Webhook URL must be an HTTPS URL without credentials or fragment');
  if (url.port && (Number(url.port) < 1 || Number(url.port) > 65535)) throw new Error('Invalid webhook port');
  return url;
}

/** Resolve every A/AAAA answer and reject the hostname if any answer is non-public. */
export async function resolvePublicWebhookTarget(raw: string, resolver: Resolver = resolveAll): Promise<{ url: URL; addresses: ResolvedAddress[] }> {
  const url = parseWebhookUrl(raw);
  const hostname = url.hostname.replace(/^\[|\]$/g, '').replace(/\.$/, '');
  let addresses: ResolvedAddress[];
  if (isIP(hostname)) addresses = [{ address: hostname, family: isIP(hostname) }];
  else {
    try { addresses = await resolver(hostname); }
    catch { throw new Error('Webhook hostname DNS resolution failed'); }
  }
  if (!addresses.length || addresses.some(a => !isPublicWebhookAddress(a.address))) throw new Error('Webhook hostname resolves to a non-public address');
  return { url, addresses };
}

/** HTTPS POST pinned to the validated DNS result, preventing DNS-rebinding between check and connect. */
export async function postWebhookSafely(raw: string, body: string, headers: Record<string, string>, timeoutMs = 10_000, resolver: Resolver = resolveAll): Promise<{ statusCode: number; headers: IncomingHttpHeaders }> {
  const { url, addresses } = await resolvePublicWebhookTarget(raw, resolver);
  const chosen = addresses[0];
  return new Promise((resolve, reject) => {
    const req = https.request(url, {
      method: 'POST', headers, agent: false,
      ...(isIP(url.hostname.replace(/^\[|\]$/g, '')) ? {} : { servername: url.hostname }),
      rejectUnauthorized: true,
      lookup: ((_hostname: string, _options: unknown, callback: (err: NodeJS.ErrnoException | null, address: string, family: number) => void) => callback(null, chosen.address, chosen.family)) as never,
    }, res => {
      res.resume();
      res.once('end', () => {
        const statusCode = res.statusCode ?? 0;
        if (statusCode < 200 || statusCode >= 300) reject(new Error(`webhook HTTP ${statusCode}`));
        else resolve({ statusCode, headers: res.headers });
      });
    });
    req.setTimeout(timeoutMs, () => req.destroy(new Error('webhook request timed out')));
    req.once('error', reject);
    req.end(body);
  });
}
