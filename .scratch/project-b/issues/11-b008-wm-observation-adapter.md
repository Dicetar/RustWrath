# 11 — B-008: WM observation adapter

**Status (2026-12-04 audit):** Superseded — the transport/consumer contract now lives in `docs/opencode/convergence-consumer.md` (loopback TCP, length-prefixed JSON; receiver/store/context hashes) and the remaining acceptance is tracked by 16 (receiver) and 17 (WM context).

**What to build:** small local transport (named pipe or loopback WebSocket — chosen after checking current WM dependencies; gRPC optional, not required) exposing the 08 observation export to the existing Python WM perception/context owners. Server event ingestion remains authoritative for outcomes; the client channel is additive. Session/player scope preserved across reconnect.

**Blocked by:** 07 (observation contract shape), 08 (export populated).

**Status:** ready-for-agent

- [ ] WM reads a live session's observation stream end-to-end
- [ ] Transport choice recorded with dependency rationale
- [ ] No second director/registry created in the client
