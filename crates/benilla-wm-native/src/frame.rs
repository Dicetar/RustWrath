use std::io::{Read, Write};
use std::net::TcpStream;

use serde::{Deserialize, Serialize};

use crate::action::{ActionRequest, ActionResult};
use crate::error::{Error, Result};
use crate::health::SourceHealth;
use crate::observation::Observation;

/// Wire protocol name.
pub const PROTOCOL_NAME: &str = "benilla.wm_native";

/// Wire protocol version.
pub const PROTOCOL_VERSION: u32 = 2;

/// Hard frame bound shared by the Rust sender and Python receiver.
pub const MAX_FRAME_BYTES: usize = 64 * 1024;

#[derive(Serialize)]
pub(crate) struct HelloFrame<'a> {
    #[serde(rename = "type")]
    pub kind: &'static str,
    pub protocol: &'static str,
    pub protocol_version: u32,
    pub schema_version: &'static str,
    pub token: &'a str,
}

#[derive(Serialize)]
pub(crate) struct ObservationFrame<'a> {
    #[serde(rename = "type")]
    pub kind: &'static str,
    pub observation: &'a Observation,
}

#[derive(Serialize)]
pub(crate) struct HealthFrame<'a> {
    #[serde(rename = "type")]
    pub kind: &'static str,
    pub health: &'a SourceHealth,
}

#[derive(Serialize)]
pub(crate) struct ActionResultFrame<'a> {
    #[serde(rename = "type")]
    pub kind: &'static str,
    pub result: &'a ActionResult,
}

/// The client-content compatibility this build admits. A native module is a separate,
/// owner-controlled delivery path, so a content offer that asks for anything else is refused.
pub const CONTENT_COMPATIBILITY: &str = "wrath-3.3.5a.12340/data-ui-only";

/// The session/actor a content offer is addressed to. The transport refuses an offer that does not
/// match the scope of the last observation it published, so one WM session cannot offer content to
/// another player's client.
#[derive(Clone, Copy, Debug, Deserialize, Eq, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct ContentScope {
    pub session_epoch: u64,
    pub player_guid: u64,
}

impl ContentScope {
    pub fn new(session_epoch: u64, player_guid: u64) -> Result<Self> {
        if session_epoch == 0 {
            return Err(Error::InvalidContentOffer(
                "content scope session_epoch is zero",
            ));
        }
        if player_guid == 0 {
            return Err(Error::InvalidContentOffer(
                "content scope player_guid is zero",
            ));
        }
        Ok(Self {
            session_epoch,
            player_guid,
        })
    }
}

/// One inbound content package offer. This type is intake only: nothing here opens an archive, a
/// shared library or a DLL. A caller may stage it through the existing content-revision seam, but
/// receiving an offer never applies it.
#[derive(Clone, Debug, Deserialize, Eq, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct ContentOffer {
    pub package_id: String,
    pub version: String,
    pub content_hash: String,
    pub compatibility: String,
    pub scope: ContentScope,
}

impl ContentOffer {
    pub fn validate(&self) -> Result<()> {
        if self.package_id.trim().is_empty() {
            return Err(Error::InvalidContentOffer(
                "content offer package_id is empty",
            ));
        }
        if self.version.trim().is_empty() {
            return Err(Error::InvalidContentOffer("content offer version is empty"));
        }
        if self.content_hash.trim().is_empty() {
            return Err(Error::InvalidContentOffer(
                "content offer content_hash is empty",
            ));
        }
        if self.compatibility != CONTENT_COMPATIBILITY {
            return Err(Error::InvalidContentOffer(
                "content offer compatibility is not data/UI-only for this client",
            ));
        }
        self.scope.validate()
    }
}

impl ContentScope {
    fn validate(&self) -> Result<()> {
        if self.session_epoch == 0 {
            return Err(Error::InvalidContentOffer(
                "content scope session_epoch is zero",
            ));
        }
        if self.player_guid == 0 {
            return Err(Error::InvalidContentOffer(
                "content scope player_guid is zero",
            ));
        }
        Ok(())
    }
}

/// Identity and scope admission for one offer. Pure by design: refusing an offer writes no frame
/// and applies nothing, so a bad offer cannot become a send or a load.
pub(crate) fn validate_content_offer_for_scope(
    offer: &ContentOffer,
    current: Option<ContentScope>,
) -> Result<()> {
    offer.validate()?;
    let Some(expected) = current else {
        return Err(Error::UnscopedContentOffer);
    };
    if offer.scope != expected {
        return Err(Error::ContentOfferScopeMismatch {
            expected_session_epoch: expected.session_epoch,
            expected_player_guid: expected.player_guid,
            offered_session_epoch: offer.scope.session_epoch,
            offered_player_guid: offer.scope.player_guid,
        });
    }
    Ok(())
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub(crate) enum ServerFrame {
    HelloAck {
        protocol: String,
        protocol_version: u32,
        schema_version: String,
        max_frame_bytes: u32,
    },
    Ack {
        sequence: u64,
        state_revision: u64,
        world_generation: u64,
    },
    /// One typed player intent from WM; answered by [`ActionResultFrame`] on this connection.
    ActionRequest {
        request: ActionRequest,
    },
    /// A best-effort admission-level cancellation; the client cannot recall a sent command.
    ActionCancel {
        request_id: String,
    },
    HealthAck {
        session_epoch: u64,
        world_generation: u64,
        player_guid: u64,
    },
    /// A content package offer. Intake only: the caller decides whether to stage it.
    ContentOffer {
        package_id: String,
        version: String,
        content_hash: String,
        compatibility: String,
        scope: ContentScope,
    },
    Error {
        code: String,
        message: String,
    },
}

pub(crate) fn encode<T: Serialize>(value: &T) -> Result<Vec<u8>> {
    let bytes = serde_json::to_vec(value)?;
    if bytes.is_empty() {
        return Err(Error::EmptyFrame);
    }
    if bytes.len() > MAX_FRAME_BYTES {
        return Err(Error::FrameTooLarge {
            len: bytes.len(),
            max: MAX_FRAME_BYTES,
        });
    }
    Ok(bytes)
}

pub(crate) fn write_frame(stream: &mut TcpStream, payload: &[u8]) -> Result<()> {
    if payload.is_empty() {
        return Err(Error::EmptyFrame);
    }
    if payload.len() > MAX_FRAME_BYTES {
        return Err(Error::FrameTooLarge {
            len: payload.len(),
            max: MAX_FRAME_BYTES,
        });
    }

    let length = payload.len() as u32;
    stream.write_all(&length.to_be_bytes())?;
    stream.write_all(payload)?;
    stream.flush()?;
    Ok(())
}

pub(crate) fn read_frame(stream: &mut TcpStream) -> Result<Vec<u8>> {
    let mut header = [0_u8; 4];
    stream.read_exact(&mut header)?;

    let length = u32::from_be_bytes(header) as usize;
    if length == 0 {
        return Err(Error::EmptyFrame);
    }
    if length > MAX_FRAME_BYTES {
        return Err(Error::FrameTooLarge {
            len: length,
            max: MAX_FRAME_BYTES,
        });
    }

    let mut payload = vec![0_u8; length];
    stream.read_exact(&mut payload)?;
    Ok(payload)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scope(session_epoch: u64, player_guid: u64) -> ContentScope {
        ContentScope {
            session_epoch,
            player_guid,
        }
    }

    fn offer() -> ContentOffer {
        ContentOffer {
            package_id: "wrath/northshire-ui".to_owned(),
            version: "sha1-0123456789ab".to_owned(),
            content_hash: "0123456789abcdef0123456789abcdef01234567".to_owned(),
            compatibility: CONTENT_COMPATIBILITY.to_owned(),
            scope: scope(7, 42),
        }
    }

    #[test]
    fn a_content_offer_frame_round_trips_identity_version_hash_and_scope() {
        let frame: ServerFrame = serde_json::from_value(serde_json::json!({
            "type": "content_offer",
            "package_id": "wrath/northshire-ui",
            "version": "sha1-0123456789ab",
            "content_hash": "0123456789abcdef0123456789abcdef01234567",
            "compatibility": CONTENT_COMPATIBILITY,
            "scope": { "session_epoch": 7, "player_guid": 42 }
        }))
        .expect("the inbound content-offer frame decodes");
        let decoded = match frame {
            ServerFrame::ContentOffer {
                package_id,
                version,
                content_hash,
                compatibility,
                scope,
            } => ContentOffer {
                package_id,
                version,
                content_hash,
                compatibility,
                scope,
            },
            other => panic!("expected a content offer, got {other:?}"),
        };
        assert_eq!(decoded, offer());

        // The same typed offer survives a full encode/decode round trip.
        let bytes = encode(&decoded).expect("the offer encodes");
        let round_tripped: ContentOffer =
            serde_json::from_slice(&bytes).expect("the encoded offer decodes");
        assert_eq!(round_tripped, decoded);
    }

    #[test]
    fn an_unscoped_content_offer_is_refused_without_a_send() {
        let error = validate_content_offer_for_scope(&offer(), None)
            .expect_err("an offer with no published scope is refused");
        assert!(matches!(error, Error::UnscopedContentOffer));
        assert!(error
            .to_string()
            .contains("no published session/actor scope"));

        let error = validate_content_offer_for_scope(&offer(), Some(scope(8, 42)))
            .expect_err("a mismatched session scope is refused");
        assert!(matches!(
            error,
            Error::ContentOfferScopeMismatch {
                expected_session_epoch: 8,
                expected_player_guid: 42,
                offered_session_epoch: 7,
                offered_player_guid: 42,
            }
        ));
        // Admission is pure: refusing wrote no frame and applied no content.
    }
}
