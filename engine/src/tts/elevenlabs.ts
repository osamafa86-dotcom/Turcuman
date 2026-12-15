import type { Config } from "../config.js";
import { TtsError, type Tts, type TtsRequest } from "./types.js";

export class ElevenLabsTts implements Tts {
  constructor(
    private readonly cfg: Config,
    private readonly fetchImpl: typeof fetch = fetch,
  ) {}

  async *synthesize(req: TtsRequest, signal: AbortSignal): AsyncGenerator<Buffer> {
    if (signal.aborted) return;
    const voiceId = req.voice === "calm" ? this.cfg.voiceCalmId : this.cfg.voiceClearId;
    const url = `${this.cfg.elevenLabsBaseUrl}/v1/text-to-speech/${encodeURIComponent(voiceId)}/stream?output_format=pcm_24000`;
    const body: Record<string, unknown> = {
      text: req.text,
      model_id: this.cfg.ttsModel,
      language_code: req.lang,
      voice_settings: { speed: req.rate },
    };
    if (req.previousText !== undefined && req.previousText !== "") body.previous_text = req.previousText;

    const ctl = new AbortController();
    const onAbort = (): void => ctl.abort();
    signal.addEventListener("abort", onAbort, { once: true });
    let reader: ReadableStreamDefaultReader<Uint8Array> | undefined;
    try {
      let res: Response;
      try {
        res = await this.fetchImpl(url, {
          method: "POST",
          headers: { "xi-api-key": this.cfg.elevenLabsApiKey, "content-type": "application/json" },
          body: JSON.stringify(body),
          signal: ctl.signal,
        });
      } catch (e) {
        if (signal.aborted) return;
        throw new TtsError("tts request failed", { cause: e });
      }
      if (!res.ok) {
        await res.body?.cancel().catch(() => undefined);
        throw new TtsError(`tts http ${res.status}`, { status: res.status });
      }
      if (res.body === null) return;
      reader = res.body.getReader();
      let carry: Buffer = Buffer.alloc(0);
      for (;;) {
        let r: ReadableStreamReadResult<Uint8Array>;
        try {
          r = await reader.read();
        } catch (e) {
          if (signal.aborted) return;
          throw new TtsError("tts stream failed", { cause: e });
        }
        if (r.done) return; // a single leftover odd byte is dropped
        if (signal.aborted) return;
        const data = carry.length === 0 ? Buffer.from(r.value) : Buffer.concat([carry, r.value]);
        const even = data.length - (data.length % 2);
        carry = data.subarray(even);
        if (even > 0) yield data.subarray(0, even);
      }
    } finally {
      signal.removeEventListener("abort", onAbort);
      ctl.abort();
      await reader?.cancel().catch(() => undefined);
    }
  }
}
