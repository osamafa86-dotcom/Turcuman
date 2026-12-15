import type { Lang } from "../protocol.js";

export interface SttToken { text: string; isFinal: boolean; language?: string; confidence?: number; endpoint?: boolean }
export interface SttStream {
  sendAudio(pcm: Buffer): void; finalize(): void; keepAlive(): void; close(): Promise<void>;
  onTokens(cb: (tokens: SttToken[]) => void): void; onError(cb: (e: Error) => void): void;
}
export type SttFactory = (cfg: { languages: [Lang, Lang] }) => Promise<SttStream>;
