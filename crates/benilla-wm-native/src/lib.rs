//! Bounded, loopback-only transport seam for native client observations.
//!
//! This crate owns the wire contract that GLM's application-boundary producer adapter can call and
//! that the Python WM receiver validates. It is not a packet reducer, combat authority, scheduler,
//! or general-purpose network API.
//!
//! # Contract
//!
//! - TCP loopback only, one active connection per receiver.
//! - 4-byte big-endian JSON length prefix. Frames are non-empty and at most
//!   [`MAX_FRAME_BYTES`].
//! - A required owner-provided bearer token is sent once in `hello`; it is never logged here.
//! - Observations are versioned, player-scoped, session-scoped, and sequence/revision ordered.
//! - [`LoopbackSink`] is synchronous. [`ObservationPublisher`] moves connect, handshake, and writes
//!   to one worker with a latest-only bounded handoff and explicit reconnect backoff. A busy
//!   handoff returns a caller-retained snapshot, not a dropped error.
//! - [`ProducerSnapshot`] is the accessor-based conversion boundary; it does not require a
//!   mirrored producer struct or a bridge dependency in the packet reducer. [`pump_once`] keeps
//!   the producer as the single retry owner and acknowledges only an accepted handoff.
//!
//! The matching Python receiver lives under `integrations/wm-native`.

#![forbid(unsafe_code)]

mod action;
mod auth;
mod client;
mod error;
mod frame;
mod health;
mod observation;
mod producer;
mod publisher;
mod pump;

pub use action::{
    ActionCorrelation, ActionEvidence, ActionIntent, ActionRequest, ActionResult, ActionStatus,
    MoveDirection, MAX_ACTION_DETAIL_CHARS, MAX_REQUEST_ID_CHARS,
};
pub use auth::AuthToken;
pub use client::{
    AckReceipt, HealthAckReceipt, LoopbackConfig, LoopbackSink, PeerState, SendReceipt,
    DEFAULT_PORT,
};
pub use error::{Error, Result};
pub use frame::{
    ContentOffer, ContentScope, CONTENT_COMPATIBILITY, MAX_FRAME_BYTES, PROTOCOL_NAME,
    PROTOCOL_VERSION,
};
pub use health::{SourceHealth, SourceSessionState};
pub use observation::{
    ActivityState, AuraKnowledge, AuraObservation, AurasObservation, CastObservation, CastOutcome,
    ChannelObservation, CombatObservation, ContentStatus, DeathObservation, LastCastEndObservation,
    Observation, Position, ResourceObservation, SpellTargetsObservation, TargetObservation,
    TerminalState, Visibility, MAX_AURA_SLOTS, MAX_VISIBLE_GUIDS, OBSERVATION_SCHEMA_VERSION,
    POWER_PAIR_COUNT,
};
pub use producer::{observation_from_producer, ProducerPosition, ProducerSnapshot};
pub use publisher::{
    replace_publisher, retire_publisher, ActionBridge, LinkState, ObservationPublisher,
    PublishOutcome, PublishReceipt, PublisherConfig, PublisherHealth, PublisherRetirement,
    RetainReason, RetainedObservation, SnapshotStamp, WorkerState, DEFAULT_BUSY_RETRY_DELAY,
    DEFAULT_HEALTH_POLL_INTERVAL, DEFAULT_HEALTH_SEND_INTERVAL, DEFAULT_PRODUCER_HEALTH_TTL,
    DEFAULT_RECONNECT_INITIAL_DELAY, DEFAULT_RECONNECT_MAX_DELAY, DEFAULT_RETRY_MAX_AGE,
};
pub use pump::{pump_once, ProducerExportError, ProducerSession, PumpError, PumpResult};
