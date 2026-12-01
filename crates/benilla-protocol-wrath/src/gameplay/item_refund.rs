//! 12340 item refund messages: what a refundable purchase would give back, and the refund's
//! outcome.
//!
//! Layouts are the pinned AzerothCore writers (`D:/Projects/wow/server/WM_BridgeLab/src/azerothcore`
//! at `5e741c37364f4ec5e3bc2860bcf21f13812fb66d`), `src/server/game/Entities/Player/Player.cpp`:
//!
//! * `SMSG_ITEM_REFUND_INFO_RESPONSE` (`0x4B2`): `Player::SendRefundInfo`, `:15658-15670`
//! * `SMSG_ITEM_REFUND_RESULT` (`0x4B5`): `Player::RefundItem`, `:15712-15774`
//!
//! The item cost block is `MAX_ITEM_EXTENDED_COST_REQUIREMENTS` (5, `DBCStructure.h:1221`)
//! `(item, count)` pairs. This module owns no state.

use super::Reader;
use anyhow::Result;

/// `MAX_ITEM_EXTENDED_COST_REQUIREMENTS` (`DBCStructure.h:1221`).
pub const MAX_REFUND_ITEMS: usize = 5;

/// What the purchase cost, and so what a refund returns: `u32 money, u32 honor, u32 arena`, then
/// [`MAX_REFUND_ITEMS`] `u32 item, u32 count` pairs (zero pairs are unused slots).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct RefundCost {
    pub money: u32,
    pub honor: u32,
    pub arena: u32,
    pub items: [(u32, u32); MAX_REFUND_ITEMS],
}

fn read_cost(r: &mut Reader<'_>) -> Result<RefundCost> {
    let money = r.u32()?;
    let honor = r.u32()?;
    let arena = r.u32()?;
    let mut items = [(0, 0); MAX_REFUND_ITEMS];
    for item in &mut items {
        *item = (r.u32()?, r.u32()?);
    }
    Ok(RefundCost {
        money,
        honor,
        arena,
        items,
    })
}

/// `CMSG_ITEM_REFUND` (`ItemHandler.cpp:1440-1455`, the reference's `CMSG_ITEM_PURCHASE_REFUND`,
/// `ContainerFrame_Scripts.cpp:1139`): `u64 item guid`. The client never sends
/// `CMSG_ITEM_REFUND_INFO`; the server pushes the receipt on storing a refundable purchase.
pub fn encode_item_refund(item: u64) -> Vec<u8> {
    item.to_le_bytes().to_vec()
}

/// `SMSG_ITEM_REFUND_INFO_RESPONSE`: `u64 item`, the [`RefundCost`], `u32 unknown` (always 0) and
/// `u32 played_since_purchase`, the seconds of play time since the purchase.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ItemRefundInfo {
    pub item: u64,
    pub cost: RefundCost,
    pub unknown: u32,
    pub played_since_purchase: u32,
}

pub fn read_item_refund_info_response(body: &[u8]) -> Result<ItemRefundInfo> {
    let mut r = Reader::new(body);
    let info = ItemRefundInfo {
        item: r.u64()?,
        cost: read_cost(&mut r)?,
        unknown: r.u32()?,
        played_since_purchase: r.u32()?,
    };
    r.finish()?;
    Ok(info)
}

/// `SMSG_ITEM_REFUND_RESULT`: `u64 item, u32 error`, followed by the [`RefundCost`] only when
/// `error` is 0. AzerothCore's only failure code is 10.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ItemRefundResult {
    pub item: u64,
    pub error: u32,
    pub refunded: Option<RefundCost>,
}

pub fn read_item_refund_result(body: &[u8]) -> Result<ItemRefundResult> {
    let mut r = Reader::new(body);
    let item = r.u64()?;
    let error = r.u32()?;
    let refunded = if error == 0 {
        Some(read_cost(&mut r)?)
    } else {
        None
    };
    r.finish()?;
    Ok(ItemRefundResult {
        item,
        error,
        refunded,
    })
}
