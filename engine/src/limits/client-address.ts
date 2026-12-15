import { isIP } from "node:net";

/** Every address the server cannot read counts under this one key. */
const UNKNOWN = "unknown";
const MAPPED_V4_PREFIX = [0, 0, 0, 0, 0, 0xffff];

/**
 * R55: the key a request counts under. With no trusted proxy, the socket's address. Behind `hops`
 * trusted proxies, the `hops`-th entry from the right of X-Forwarded-For (every header line joined),
 * falling back to the socket address when the header is missing or shorter. The left-most entries
 * are the client's own word and are never trusted.
 */
export function clientKey(o: { remoteAddress: string | undefined; forwardedFor: string | string[] | undefined; hops: number }): string {
  if (o.hops === 0) return addressKey(o.remoteAddress);
  const entries = [o.forwardedFor ?? []].flat().join(",").split(",").map(e => e.trim()).filter(e => e !== "");
  return addressKey(entries.length >= o.hops ? entries[entries.length - o.hops] : o.remoteAddress);
}

/**
 * An address normalised for counting: IPv4 as is, an IPv4-mapped IPv6 address as its IPv4 address,
 * any other IPv6 address by its /64 prefix, anything unparsable as "unknown".
 */
export function addressKey(address: string | undefined): string {
  if (address === undefined) return UNKNOWN;
  const kind = isIP(address);
  if (kind === 4) return address;
  if (kind !== 6) return UNKNOWN;
  const groups = ipv6Groups(address);
  if (groups === undefined) return UNKNOWN;
  if (MAPPED_V4_PREFIX.every((g, i) => groups[i] === g)) {
    const [hi = 0, lo = 0] = groups.slice(6);
    return [hi >> 8, hi & 0xff, lo >> 8, lo & 0xff].join(".");
  }
  return `${groups.slice(0, 4).map(g => g.toString(16)).join(":")}::/64`;
}

/** The eight 16-bit groups of an address `isIP` accepted as IPv6 (a zone id is dropped). */
function ipv6Groups(address: string): number[] | undefined {
  let a = address.split("%")[0] ?? "";
  const lastColon = a.lastIndexOf(":");
  const tail = a.slice(lastColon + 1);
  if (tail.includes(".")) { // an embedded IPv4 address is the last two groups
    const b = tail.split(".").map(Number);
    a = `${a.slice(0, lastColon + 1)}${(((b[0] ?? 0) << 8) | (b[1] ?? 0)).toString(16)}:${(((b[2] ?? 0) << 8) | (b[3] ?? 0)).toString(16)}`;
  }
  const halves = a.split("::");
  const split = (s: string | undefined): string[] => (s === undefined || s === "" ? [] : s.split(":"));
  const head = split(halves[0]);
  const rest = split(halves[1]);
  const zeros = halves.length === 2 ? 8 - head.length - rest.length : 0;
  const groups = [...head, ...Array<string>(Math.max(0, zeros)).fill("0"), ...rest].map(g => Number.parseInt(g, 16));
  return groups.length === 8 && groups.every(g => Number.isInteger(g) && g >= 0 && g <= 0xffff) ? groups : undefined;
}
