//! 12340 barber shop messages.
//!
//! Layouts are the pinned AzerothCore writers (`D:/Projects/wow/server/WM_BridgeLab/src/azerothcore`
//! at `5e741c37364f4ec5e3bc2860bcf21f13812fb66d`):
//!
//! * `SMSG_ENABLE_BARBER_SHOP` (`0x427`): `GameObject::Use` for a barber chair,
//!   `src/server/game/Entities/GameObject/GameObject.cpp:2031`, an empty body
//! * `SMSG_BARBER_SHOP_RESULT` (`0x428`): `HandleAlterAppearance`,
//!   `src/server/game/Handlers/CharacterHandler.cpp:1525-1559`, one `u32`: 0 done, 1 not enough
//!   money, 2 not seated in the chair
//!
//! This module owns no state.

use super::{DecodeError, Reader};
use anyhow::Result;

/// `SMSG_ENABLE_BARBER_SHOP`: the body must be empty.
pub fn read_enable_barber_shop(body: &[u8]) -> Result<()> {
    if body.is_empty() {
        Ok(())
    } else {
        Err(DecodeError::trailing(body.len()).into())
    }
}

/// `SMSG_BARBER_SHOP_RESULT`: the result code.
pub fn read_barber_shop_result(body: &[u8]) -> Result<u32> {
    let mut r = Reader::new(body);
    let result = r.u32()?;
    r.finish()?;
    Ok(result)
}
