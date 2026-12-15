import type { Config } from "../config.js";
import { elevenLabsSttFactory } from "./elevenlabs.js";
import { sonioxFactory } from "./soniox.js";
import type { SttFactory } from "./types.js";

/** R91: the speech-to-text factory of the vendor STT_VENDOR names. */
export function makeStt(cfg: Config): SttFactory {
  switch (cfg.sttVendor) {
    case "elevenlabs": return elevenLabsSttFactory(cfg);
    case "soniox": return sonioxFactory(cfg);
  }
}
