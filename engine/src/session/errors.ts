import type { ServerMsg } from "../protocol.js";

export type ErrorMsg = Extract<ServerMsg, { type: "error" }>;
export type ErrorCode = ErrorMsg["code"];

/** One fixed message per code (task-10 rulings, rule 2). */
const MESSAGES: Record<ErrorCode, string> = {
  translation_failed: "translation failed",
  translation_declined: "translation declined",
  tts_failed: "speech failed",
  stt_unavailable: "speech recognition unavailable",
  unsupported_pair: "unsupported language pair",
  bad_message: "bad message",
  limit_reached: "limit reached",
  internal: "internal error",
  unauthorized: "unauthorized",
};

/** An `error` message; `id` is set when it concerns an utterance or a replay. */
export function errorMsg(code: ErrorCode, fatal: boolean, id?: string): ErrorMsg {
  const msg: ErrorMsg = { type: "error", code, message: MESSAGES[code], fatal };
  if (id !== undefined) msg.id = id;
  return msg;
}
