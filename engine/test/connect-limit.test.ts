import { addressKey, clientKey } from "../src/limits/client-address.js";
import { ConnectLimiter } from "../src/limits/connect-limit.js";

// R55: a fixed window per client address, on an injected clock.

function limiter(limit: number, windowMs: number): { l: ConnectLimiter; clock: { t: number } } {
  const clock = { t: 1_000_000 };
  return { l: new ConnectLimiter({ limit, windowMs, now: () => clock.t }), clock };
}

describe("ConnectLimiter", () => {
  test("allows `limit` requests per key per window; refused requests count too", () => {
    const { l } = limiter(3, 60_000);
    expect([1, 2, 3].map(() => l.hit("a"))).toEqual([{ ok: true, count: 1 }, { ok: true, count: 2 }, { ok: true, count: 3 }]);
    expect(l.hit("a")).toEqual({ ok: false, count: 4 });
    expect(l.hit("a")).toEqual({ ok: false, count: 5 });
    expect(l.hit("b")).toEqual({ ok: true, count: 1 }); // another address is counted on its own
  });

  test("a new window starts exactly `windowMs` after the first request of the last one", () => {
    const { l, clock } = limiter(1, 60_000);
    expect(l.hit("a").ok).toBe(true);
    clock.t += 59_999;
    expect(l.hit("a")).toEqual({ ok: false, count: 2 });
    clock.t += 1;
    expect(l.hit("a")).toEqual({ ok: true, count: 1 });
  });

  test("expired windows are pruned on the next request", () => {
    const { l, clock } = limiter(5, 1_000);
    l.hit("a"); l.hit("b");
    clock.t += 500;
    l.hit("c");
    expect(l.size).toBe(3);
    clock.t += 500; // a and b expire, c has 500 ms left
    l.hit("d");
    expect(l.size).toBe(2);
    clock.t += 500;
    l.hit("c"); // c's window is over: a new one, moved to the back
    expect(l.size).toBe(2);
    clock.t += 500;
    l.hit("e"); // d expired; c (renewed 500 ms ago) stays
    expect(l.size).toBe(2);
  });

  test("never holds more than 10 000 keys: past that the oldest window is evicted", () => {
    const { l, clock } = limiter(1, 60_000);
    for (let i = 0; i < 10_000; i++) { l.hit(`k${i}`); clock.t += 1; }
    expect(l.size).toBe(10_000);
    l.hit("new");
    expect(l.size).toBe(10_000);
    expect(l.hit("k0")).toEqual({ ok: true, count: 1 }); // k0 was evicted (and k1 makes room for it now)
    expect(l.hit("k2")).toEqual({ ok: false, count: 2 });
  });
});

describe("addressKey", () => {
  test.each([
    ["1.2.3.4", "1.2.3.4"],
    ["::ffff:1.2.3.4", "1.2.3.4"],
    ["::FFFF:1.2.3.4", "1.2.3.4"],
    ["::ffff:102:304", "1.2.3.4"],
    ["2001:db8:1:2:3:4:5:6", "2001:db8:1:2::/64"],
    ["2001:DB8:1:2::9", "2001:db8:1:2::/64"],
    ["2001:db8::1", "2001:db8:0:0::/64"],
    ["2001:0db8:0000:0000:ffff::2", "2001:db8:0:0::/64"],
    ["::1", "0:0:0:0::/64"],
    ["::", "0:0:0:0::/64"],
    ["fe80::1%eth0", "fe80:0:0:0::/64"],
    ["64:ff9b::1.2.3.4", "64:ff9b:0:0::/64"],
  ])("%s counts as %s", (address, key) => {
    expect(addressKey(address)).toBe(key);
  });

  test.each([[undefined], [""], ["garbage"], ["1.2.3.4:80"], ["[::1]:80"], ["1.2.3"], ["unknown"]])("%s counts as unknown", address => {
    expect(addressKey(address)).toBe("unknown");
  });
});

describe("clientKey", () => {
  const remoteAddress = "10.0.0.7";

  test("with no trusted proxy, the socket address; X-Forwarded-For is ignored", () => {
    expect(clientKey({ remoteAddress, forwardedFor: "1.1.1.1", hops: 0 })).toBe("10.0.0.7");
    expect(clientKey({ remoteAddress: "::ffff:10.0.0.7", forwardedFor: undefined, hops: 0 })).toBe("10.0.0.7");
  });

  test("with n trusted proxies, the n-th entry from the right of every header line joined", () => {
    expect(clientKey({ remoteAddress, forwardedFor: "6.6.6.6, 1.1.1.1", hops: 1 })).toBe("1.1.1.1");
    expect(clientKey({ remoteAddress, forwardedFor: "6.6.6.6, 1.1.1.1", hops: 2 })).toBe("6.6.6.6");
    expect(clientKey({ remoteAddress, forwardedFor: ["6.6.6.6", "1.1.1.1 ,2.2.2.2"], hops: 2 })).toBe("1.1.1.1");
    expect(clientKey({ remoteAddress, forwardedFor: "6.6.6.6,1.1.1.1:443", hops: 1 })).toBe("unknown");
  });

  test("a missing header, or one with fewer than n entries, falls back to the socket address", () => {
    expect(clientKey({ remoteAddress, forwardedFor: undefined, hops: 1 })).toBe("10.0.0.7");
    expect(clientKey({ remoteAddress, forwardedFor: "  ", hops: 1 })).toBe("10.0.0.7");
    expect(clientKey({ remoteAddress, forwardedFor: "1.1.1.1", hops: 2 })).toBe("10.0.0.7");
    expect(clientKey({ remoteAddress: undefined, forwardedFor: undefined, hops: 1 })).toBe("unknown");
  });
});
