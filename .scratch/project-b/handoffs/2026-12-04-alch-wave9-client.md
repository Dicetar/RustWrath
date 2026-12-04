# Alchemy wave 9 client pieces

Status: parked
Owner: Codex / GPT-6.1 Terra
Branch: feat/alch-wave9-client
Issue: none
Next: implement the RWALCH registry in the chat receive path and connect it to local aura state and screen rendering.

No client implementation or protocol changes have been made. Addon messages enter through
`crates/benilla-app/src/ui_chat/net.rs`; the cinematic cover is in `screen_fade.rs` and owns
its own fade state. Registry delivery still needs self-whisper validation and lifecycle cleanup.
All nine requested pieces and their protocol documentation remain open.

CI: not run. Cargo and client runs were not run. No client restart requirements have been
established because no client code changed.
