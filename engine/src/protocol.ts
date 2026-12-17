import { z } from "zod";

export type Lang = "ar" | "tr" | "en";
export type Who = "me" | "guest";
export interface Flag { n: number; start: number; end: number }

const lang = z.enum(["ar", "tr", "en"]);
export const VOICE_KINDS = ["woman-calm", "woman-clear", "man-calm", "man-clear"] as const;
export type VoiceKind = (typeof VOICE_KINDS)[number];
/** What the apps send: the two values of builds 1–4 stay as aliases of a kind. */
export type WireVoice = "calm" | "clear" | VoiceKind;
/** `calm` means `man-calm` and `clear` means `woman-clear`, for good: the voices the installed apps already play. */
export function voiceKind(v: WireVoice): VoiceKind {
  return v === "calm" ? "man-calm" : v === "clear" ? "woman-clear" : v;
}
const wireVoice = z.enum(["calm", "clear", ...VOICE_KINDS]);
const who = z.enum(["me", "guest"]);
const id = z.string().min(1);
const index = z.number().int().nonnegative();
const flag = z.object({ n: index, start: index, end: index });
const flags = z.array(flag);
/** A replay id (spec §3 `speak`): client-chosen, so its shape is fixed here; it is echoed and logged. */
export const REPLAY_ID = /^r[\w-]{1,32}$/;

export const clientMsgSchema = z.discriminatedUnion("type", [
  z.object({
    type: z.literal("hello"),
    v: z.literal(1),
    mine: lang,
    guest: lang,
    mode: z.enum(["auto", "ptt"]),
    speak: z.boolean(),
    voice: wireVoice,
    rate: z.union([z.literal(0.85), z.literal(1), z.literal(1.15)]),
  }).refine(m => m.mine !== m.guest, { message: "mine and guest must differ" }),
  z.object({
    type: z.literal("config"),
    guest: lang.optional(),
    mode: z.enum(["auto", "ptt"]).optional(),
    speak: z.boolean().optional(),
    voice: wireVoice.optional(),
    rate: z.union([z.literal(0.85), z.literal(1), z.literal(1.15)]).optional(),
  }),
  z.object({ type: z.literal("ptt"), who, down: z.boolean() }),
  z.object({ type: z.literal("pause") }),
  z.object({ type: z.literal("resume") }),
  z.object({ type: z.literal("playback"), id, state: z.enum(["started", "ended"]) }),
  z.object({ type: z.literal("fix"), id, flag: index, replacement: z.string().min(1).max(200) }),
  z.object({ type: z.literal("keep"), id, flag: index }),
  z.object({ type: z.literal("speak"), id: z.string().regex(REPLAY_ID), text: z.string().min(1).max(2000), lang }),
  z.object({ type: z.literal("bye") }),
]);

export const serverMsgSchema = z.discriminatedUnion("type", [
  z.object({ type: z.literal("ready"), v: z.literal(1), session: z.string(), maxSeconds: z.number().int().positive() }),
  z.object({
    type: z.literal("state"),
    phase: z.enum(["idle", "hearing", "translating", "speaking", "paused"]),
    who: who.optional(),
  }),
  z.object({ type: z.literal("partial"), id, who, lang, text: z.string() }),
  z.object({ type: z.literal("final"), id, who, lang, text: z.string(), flags }),
  z.object({ type: z.literal("delta"), id, text: z.string() }),
  z.object({ type: z.literal("translated"), id, lang, text: z.string(), flags }),
  z.object({ type: z.literal("options"), id, flag: index, options: z.tuple([z.string(), z.string()]) }),
  z.object({ type: z.literal("revised"), id, text: z.string(), flags }),
  z.object({ type: z.literal("unflagged"), id }),
  z.object({ type: z.literal("audio.start"), id, sampleRate: z.literal(24000) }),
  z.object({ type: z.literal("audio.end"), id }),
  z.object({ type: z.literal("dropped"), id, reason: z.enum(["echo", "noise"]) }),
  z.object({
    type: z.literal("error"),
    code: z.enum([
      "unauthorized", "unsupported_pair", "bad_message", "limit_reached", "stt_unavailable",
      "translation_failed", "translation_declined", "tts_failed", "internal",
    ]),
    message: z.string(),
    id: id.optional(),
    fatal: z.boolean(),
  }),
  z.object({
    type: z.literal("timing"),
    id,
    endpointMs: z.number(),
    finalMs: z.number(),
    firstTextMs: z.number(),
    firstAudioMs: z.number().optional(),
  }),
]);

export type ClientMsg = z.infer<typeof clientMsgSchema>;
export type ServerMsg = z.infer<typeof serverMsgSchema>;

export class ProtocolError extends Error {
  readonly code = "bad_message" as const;
  constructor(message: string) {
    super(message);
    this.name = "ProtocolError";
  }
}

export function parseClientMsg(raw: string): ClientMsg {
  let json: unknown;
  try {
    json = JSON.parse(raw);
  } catch {
    throw new ProtocolError("frame is not JSON");
  }
  const result = clientMsgSchema.safeParse(json);
  if (!result.success) throw new ProtocolError(result.error.issues[0]?.message ?? "invalid message");
  return result.data;
}

const MARKERS = /[⟦⟧]/;

function hasMarker(value: unknown): boolean {
  if (typeof value === "string") return MARKERS.test(value);
  if (Array.isArray(value)) return value.some(hasMarker);
  if (value !== null && typeof value === "object") return Object.values(value).some(hasMarker);
  return false;
}

export function encodeServerMsg(msg: ServerMsg): string {
  const result = serverMsgSchema.safeParse(msg);
  if (!result.success) throw new ProtocolError(result.error.issues[0]?.message ?? "invalid message");
  if (hasMarker(result.data)) throw new ProtocolError("marker characters must not reach a client");
  return JSON.stringify(result.data);
}
