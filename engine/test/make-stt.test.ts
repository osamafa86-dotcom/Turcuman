import http from "node:http";
import type { AddressInfo } from "node:net";
import { WebSocketServer } from "ws";
import { loadConfig } from "../src/config.js";
import { makeStt } from "../src/stt/index.js";

/** R95 (R98): the engine refuses an APP_TOKEN shorter than 6 characters. */
const APP_TOKEN = "test-app-token-0123456789abcdef";

const ENV = { GEMINI_API_KEY: "b", ELEVENLABS_API_KEY: "key-eleven", APP_TOKEN, VOICE_CALM_ID: "e", VOICE_CLEAR_ID: "f" };

let server: http.Server;
let wss: WebSocketServer;
let base: string;
let seen: { path: string; headers: http.IncomingHttpHeaders }[];

beforeEach(async () => {
  seen = [];
  wss = new WebSocketServer({ noServer: true });
  server = http.createServer();
  server.on("upgrade", (req, socket, head) => {
    const path = new URL(req.url ?? "/", "http://x").pathname;
    seen.push({ path, headers: req.headers });
    wss.handleUpgrade(req, socket, head, ws => {
      // ElevenLabs is open at session_started; Soniox at the upgrade.
      if (path === "/v1/speech-to-text/realtime") ws.send(JSON.stringify({ message_type: "session_started", session_id: "s" }));
    });
  });
  await new Promise<void>(r => server.listen(0, "127.0.0.1", r));
  base = `127.0.0.1:${(server.address() as AddressInfo).port}`;
});

afterEach(async () => {
  for (const c of wss.clients) c.terminate();
  await new Promise<void>(r => wss.close(() => r()));
  await new Promise<void>(r => { server.close(() => r()); server.closeAllConnections(); });
});

test("elevenlabs (the default): the ElevenLabs path with the xi-api-key header", async () => {
  const cfg = loadConfig({ ...ENV, ELEVENLABS_BASE_URL: `http://${base}`, SONIOX_URL: `ws://${base}/transcribe-websocket` });
  const s = await makeStt(cfg)({ languages: ["ar", "tr"] });
  expect(seen).toHaveLength(1);
  expect(seen[0]!.path).toBe("/v1/speech-to-text/realtime");
  expect(seen[0]!.headers["xi-api-key"]).toBe("key-eleven");
  expect(seen[0]!.headers.authorization).toBeUndefined();
  await s.close();
});

test("soniox: the Soniox URL with the bearer key", async () => {
  const cfg = loadConfig({ ...ENV, STT_VENDOR: "soniox", SONIOX_API_KEY: "key-soniox",
    ELEVENLABS_BASE_URL: `http://${base}`, SONIOX_URL: `ws://${base}/transcribe-websocket` });
  const s = await makeStt(cfg)({ languages: ["ar", "tr"] });
  expect(seen).toHaveLength(1);
  expect(seen[0]!.path).toBe("/transcribe-websocket");
  expect(seen[0]!.headers.authorization).toBe("Bearer key-soniox");
  expect(seen[0]!.headers["xi-api-key"]).toBeUndefined();
  // Soniox's close waits for the vendor's last frame; the server's close ends that wait.
  const closing = s.close();
  for (const c of wss.clients) c.close();
  await closing;
});
