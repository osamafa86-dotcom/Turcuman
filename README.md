# Tercüman

Real-time Arabic ↔ Turkish/English voice translation: a Node engine, an Android app and an iOS app that share one wire protocol.

- `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` — the design spec.
- `engine/` — the conversation engine (Node 22, TypeScript).
- `protocol/fixtures/` — conformance fixtures shared by the engine and both apps (spec §3).

```
pnpm install
pnpm --filter engine test
pnpm --filter engine typecheck
```
