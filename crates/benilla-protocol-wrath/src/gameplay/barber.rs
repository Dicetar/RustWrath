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

/// `CMSG_ALTER_APPEARANCE` (`0x426`): four `u32`s, the hair style's `BarberShopStyle.dbc` row id,
/// the hair colour itself, the facial hair's row id and the skin's row id or 0
/// (`CGBarberShop::ApplyAppearanceChange`, `0x0052EDA0`; AzerothCore `HandleAlterAppearance`,
/// `CharacterHandler.cpp:1507-1508`).
pub fn encode_alter_appearance(hair: u32, hair_color: u32, facial: u32, skin: u32) -> Vec<u8> {
    let mut body = Vec::with_capacity(16);
    for word in [hair, hair_color, facial, skin] {
        body.extend_from_slice(&word.to_le_bytes());
    }
    body
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn alter_appearance_is_four_words_in_the_handlers_order() {
        let body = encode_alter_appearance(0x101, 3, 0x202, 0);
        assert_eq!(
            body,
            [1, 1, 0, 0, 3, 0, 0, 0, 2, 2, 0, 0, 0, 0, 0, 0],
            "hair row, colour, facial row, skin row"
        );
    }
}
