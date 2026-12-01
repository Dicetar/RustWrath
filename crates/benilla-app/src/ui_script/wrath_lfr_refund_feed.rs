//! Project live 3.3.5a Looking For Raid / Looking For More search results (`SMSG_LFG_LFR_LIST`
//! `0x360`), Vendor Item Refund windows (`SMSG_ITEM_REFUND_INFO_RESPONSE` `0x4B2`,
//! `SMSG_ITEM_REFUND_RESULT` `0x4B5`), Group Member LFG Role assignments (`SMSG_GROUP_LIST`),
//! Ready Check statuses (`MSG_RAID_READY_CHECK`), and XP User Disabled state (`PLAYER_FLAGS`
//! bit `0x0100_0000`) from [`WrathWorldView`] into the Wrath UI VM.
//!
//! Outbound `WrathScopedCommand::LfgLfrJoin`, `LfgLfrLeave`, `HearthAndResurrect`,
//! `ItemRefundInfo`, and `ItemRefund` commands are drained by `wrath_rune_calendar_feed` so a
//! single feed owns the VM's scoped command queue.

use std::collections::HashMap;

use benilla_protocol_wrath::fields::{
    PLAYER_EXPERTISE, PLAYER_FLAGS, PLAYER_OFFHAND_EXPERTISE, PLAYER_SHIELD_BLOCK,
};
use benilla_protocol_wrath::gameplay::lfr_refund::LfrPlayerCharInfo;
use benilla_protocol_wrath::session::Phase;
use benilla_ui::script::{
    ScriptValue, UiTarget, WrathItemRefundView, WrathLfrPartyMemberView, WrathLfrSearchEntryView,
    WrathRefundExtendedItemView,
};
use bevy::prelude::*;

use crate::script_calls::VmWith;
use crate::ui_script::UiClock;
use crate::wrath::WrathWorldView;

/// `PLAYER_FLAGS_NO_XP_GAIN` (`0x0100_0000`) in 3.3.5a `PLAYER_FLAGS` (Behsten / Slahtz XP toggle).
const PLAYER_FLAGS_NO_XP_GAIN: u32 = 0x0100_0000;

fn wrath_class_labels(class_id: u8) -> (&'static str, &'static str) {
    match class_id {
        1 => ("Warrior", "WARRIOR"),
        2 => ("Paladin", "PALADIN"),
        3 => ("Hunter", "HUNTER"),
        4 => ("Rogue", "ROGUE"),
        5 => ("Priest", "PRIEST"),
        6 => ("Death Knight", "DEATHKNIGHT"),
        7 => ("Shaman", "SHAMAN"),
        8 => ("Mage", "MAGE"),
        9 => ("Warlock", "WARLOCK"),
        11 => ("Druid", "DRUID"),
        _ => ("Adventurer", "WARRIOR"),
    }
}

fn mask_encounter_counts(mask: u32) -> (u32, u32) {
    if mask == 0 {
        return (0, 0);
    }
    let completed = mask.count_ones();
    let total = (32 - mask.leading_zeros()).max(completed);
    (total, completed)
}

#[derive(Default)]
pub(crate) struct LfrRefundFeedMemo {
    scope: (u64, u64),
    refund_revision: u64,
    cleared_refund_revision: u64,
    cleared_refund_delivered: usize,
    roles_revision: u64,
    ready_check_revision: u64,
    xp_disabled: Option<bool>,
    expertise: Option<(u32, u32)>,
    shield_block: Option<u32>,
    facing_bits: Option<u32>,
}

pub(crate) fn feed(
    mut vm: VmWith<(
        Option<Res<'static, WrathWorldView>>,
        Option<Res<'static, UiClock>>,
    )>,
    mut memo: Local<LfrRefundFeedMemo>,
) {
    vm.turn(|script, (world, clock)| {
        let Some(script) = script else {
            return;
        };
        if script.target() != UiTarget::Wrath335 {
            *memo = LfrRefundFeedMemo::default();
            return;
        }
        let Some(world) = world.as_deref() else {
            *memo = LfrRefundFeedMemo::default();
            return;
        };
        if world.phase != Some(Phase::InWorld) || world.player_guid == 0 {
            *memo = LfrRefundFeedMemo::default();
            return;
        }

        let scope = (world.session_epoch, world.world_generation);
        if memo.scope != scope {
            *memo = LfrRefundFeedMemo {
                scope,
                refund_revision: 0,
                cleared_refund_revision: 0,
                cleared_refund_delivered: 0,
                roles_revision: 0,
                ready_check_revision: 0,
                xp_disabled: None,
                expertise: None,
                shield_block: None,
                facing_bits: None,
            };
        }

        let ui_now = clock.as_deref().map_or(0.0, |c| c.ui_now);
        let state = &world.lfr_refund;

        // 1. LFR / LFM search list (`SMSG_LFG_LFR_LIST`).
        if state.lfr_revision != 0 {
            if let Some(list) = state.lfr_list.as_ref() {
                let mut member_map: HashMap<
                    u64,
                    Vec<(WrathLfrPartyMemberView, Option<LfrPlayerCharInfo>, u8)>,
                > = HashMap::new();
                for p in &list.players {
                    let ci = p.char_info.unwrap_or_default();
                    let (class_name, class_file) = wrath_class_labels(ci.class_id);
                    let area_name = p
                        .area_id
                        .filter(|&a| a != 0)
                        .map_or_else(String::new, |a| format!("Area #{a}"));
                    let name = format!("Player {:X}", p.guid as u32);
                    let row = WrathLfrPartyMemberView {
                        guid: p.guid,
                        name,
                        level: if ci.level != 0 { ci.level } else { 80 },
                        class_name: class_name.to_owned(),
                        class_file: class_file.to_owned(),
                        area_name,
                        comment: p.comment.clone().unwrap_or_default(),
                        is_leader: p.is_leader.unwrap_or(false),
                        roles: p.roles.unwrap_or(0),
                        encounter_mask: p.encounter_mask,
                        talents: ci.talents,
                    };
                    let key = p.group_guid.filter(|&g| g != 0).unwrap_or(p.guid);
                    member_map
                        .entry(key)
                        .or_default()
                        .push((row, p.char_info, p.status.unwrap_or(0)));
                }

                let mut entries: Vec<WrathLfrSearchEntryView> =
                    Vec::with_capacity(list.groups.len() + list.players.len());
                for g in &list.groups {
                    let raw_members = member_map.remove(&g.guid).unwrap_or_default();
                    let leader_pair = raw_members
                        .iter()
                        .find(|(m, _, _)| m.is_leader)
                        .or_else(|| raw_members.first());
                    let leader_ci = leader_pair.and_then(|(_, ci, _)| *ci).unwrap_or_default();
                    let leader_status = leader_pair.map_or(0, |(_, _, st)| *st);
                    let members: Vec<WrathLfrPartyMemberView> =
                        raw_members.into_iter().map(|(m, _, _)| m).collect();
                    let leader = members.iter().find(|m| m.is_leader).or_else(|| members.first());
                    let roles = g.roles_needed.map_or_else(
                        || leader.map_or(0, |m| m.roles),
                        |[tanks, healers, dps]| {
                            let mut mask = 0u8;
                            if tanks > 0 {
                                mask |= 0x02;
                            }
                            if healers > 0 {
                                mask |= 0x04;
                            }
                            if dps > 0 {
                                mask |= 0x08;
                            }
                            mask
                        },
                    );
                    let (encounters_total, encounters_complete) =
                        mask_encounter_counts(g.encounter_mask);
                    entries.push(WrathLfrSearchEntryView {
                        guid: g.guid,
                        name: leader.map_or_else(
                            || format!("Group {:X}", g.guid as u32),
                            |m| m.name.clone(),
                        ),
                        level: leader.map_or(80, |m| m.level),
                        area_name: leader.map_or_else(String::new, |m| m.area_name.clone()),
                        class_name: leader.map_or_else(
                            || "Warrior".to_owned(),
                            |m| m.class_name.clone(),
                        ),
                        class_file: leader.map_or_else(
                            || "WARRIOR".to_owned(),
                            |m| m.class_file.clone(),
                        ),
                        comment: g.comment.clone().unwrap_or_default(),
                        party_members_count: (members.len() as u32).max(1),
                        status: leader_status,
                        encounters_total,
                        encounters_complete,
                        encounter_mask: g.encounter_mask,
                        is_leader: true,
                        roles,
                        talents: leader_ci.talents,
                        armor: leader_ci.armor,
                        spell_damage: leader_ci.spell_damage,
                        spell_heal: leader_ci.spell_heal,
                        crit_melee: leader_ci.crit_melee,
                        crit_ranged: leader_ci.crit_ranged,
                        crit_spell: leader_ci.crit_spell,
                        mp5: leader_ci.mp5,
                        mp5_combat: leader_ci.mp5_combat,
                        attack_power: leader_ci.attack_power,
                        agility: leader_ci.agility,
                        max_health: leader_ci.max_health,
                        max_power: leader_ci.max_power,
                        avg_item_level: leader_ci.avg_item_level,
                        defense_rating: leader_ci.defense_rating,
                        dodge_rating: leader_ci.dodge_rating,
                        block_rating: leader_ci.block_rating,
                        parry_rating: leader_ci.parry_rating,
                        haste_rating: leader_ci.haste_rating,
                        expertise_rating: leader_ci.expertise_rating,
                        party_members: members,
                    });
                }

                for p in &list.players {
                    if p.group_guid.filter(|&g| g != 0).is_some() {
                        continue;
                    }
                    let ci = p.char_info.unwrap_or_default();
                    let (class_name, class_file) = wrath_class_labels(ci.class_id);
                    let area_name = p
                        .area_id
                        .filter(|&a| a != 0)
                        .map_or_else(String::new, |a| format!("Area #{a}"));
                    let (encounters_total, encounters_complete) =
                        mask_encounter_counts(p.encounter_mask);
                    entries.push(WrathLfrSearchEntryView {
                        guid: p.guid,
                        name: format!("Player {:X}", p.guid as u32),
                        level: if ci.level != 0 { ci.level } else { 80 },
                        area_name,
                        class_name: class_name.to_owned(),
                        class_file: class_file.to_owned(),
                        comment: p.comment.clone().unwrap_or_default(),
                        party_members_count: 0,
                        status: p.status.unwrap_or(0),
                        encounters_total,
                        encounters_complete,
                        encounter_mask: p.encounter_mask,
                        is_leader: p.is_leader.unwrap_or(true),
                        roles: p.roles.unwrap_or(0),
                        talents: ci.talents,
                        armor: ci.armor,
                        spell_damage: ci.spell_damage,
                        spell_heal: ci.spell_heal,
                        crit_melee: ci.crit_melee,
                        crit_ranged: ci.crit_ranged,
                        crit_spell: ci.crit_spell,
                        mp5: ci.mp5,
                        mp5_combat: ci.mp5_combat,
                        attack_power: ci.attack_power,
                        agility: ci.agility,
                        max_health: ci.max_health,
                        max_power: ci.max_power,
                        avg_item_level: ci.avg_item_level,
                        defense_rating: ci.defense_rating,
                        dodge_rating: ci.dodge_rating,
                        block_rating: ci.block_rating,
                        parry_rating: ci.parry_rating,
                        haste_rating: ci.haste_rating,
                        expertise_rating: ci.expertise_rating,
                        party_members: Vec::new(),
                    });
                }

                if script.set_wrath_lfr_list(entries, state.lfr_revision) {
                    script.fire_event("UPDATE_LFG_LIST", Vec::new());
                }
            }
        }

        // 2. Vendor Item Refund metadata (`SMSG_ITEM_REFUND_INFO_RESPONSE`).
        if state.refund_revision != memo.refund_revision {
            let mut changed = false;
            for (&item_guid, (info, received_at, rev)) in &state.refunds {
                let anchor = if *received_at > 0.0 {
                    *received_at
                } else {
                    ui_now
                };
                let expires_at = anchor + f64::from(info.time_left_secs);
                let extended_items = info
                    .extended_items
                    .iter()
                    .filter(|slot| slot.item_id != 0 && slot.count != 0)
                    .map(|slot| WrathRefundExtendedItemView {
                        item_id: slot.item_id,
                        count: slot.count,
                    })
                    .collect();
                let view = WrathItemRefundView {
                    item_guid,
                    money_cost: info.money_cost,
                    honor_point_cost: info.honor_point_cost,
                    arena_point_cost: info.arena_point_cost,
                    extended_items,
                    expires_at,
                    revision: *rev,
                };
                script.set_wrath_item_refund_info(view);
                changed = true;
            }
            memo.refund_revision = state.refund_revision;
            if changed {
                script.fire_event("BAG_UPDATE", vec![ScriptValue::Int(0)]);
            }
        }

        // 3. Completed / expired item refunds (`SMSG_ITEM_REFUND_RESULT`).
        if state.cleared_refund_revision != memo.cleared_refund_revision {
            let start = if state.cleared_refunds.len() >= memo.cleared_refund_delivered {
                memo.cleared_refund_delivered
            } else {
                0
            };
            let mut cleared_any = false;
            for &guid in &state.cleared_refunds[start..] {
                script.clear_wrath_item_refund_info(guid);
                cleared_any = true;
            }
            if cleared_any {
                script.fire_event("BAG_UPDATE", vec![ScriptValue::Int(0)]);
            }
            memo.cleared_refund_revision = state.cleared_refund_revision;
            memo.cleared_refund_delivered = state.cleared_refunds.len();
        }

        // 4. Group Member LFG Role assignments (`SMSG_GROUP_LIST`).
        if state.roles_revision != memo.roles_revision {
            memo.roles_revision = state.roles_revision;
            if script.set_wrath_group_member_roles(state.member_roles.clone()) {
                script.fire_event("ROLE_CHANGED_INFORM", Vec::new());
            }
        }

        // 5. Ready Check member status (`MSG_RAID_READY_CHECK`).
        if state.ready_check_revision != memo.ready_check_revision {
            memo.ready_check_revision = state.ready_check_revision;
            script.set_wrath_ready_check_answers(state.ready_check_answers.clone());
        }

        // 6. Player descriptor fields (`PLAYER_FLAGS`, `PLAYER_EXPERTISE`,
        // `PLAYER_OFFHAND_EXPERTISE`, `PLAYER_SHIELD_BLOCK`) and world orientation (`position.o`).
        let player_entity = world.entities.get(&world.player_guid);
        let player_raw = player_entity.and_then(|e| e.player_fields.as_ref());

        let xp_disabled = player_raw.map_or(false, |raw| {
            (raw.word_or_zero(PLAYER_FLAGS) & PLAYER_FLAGS_NO_XP_GAIN) != 0
        });
        if memo.xp_disabled != Some(xp_disabled) {
            let had_prev = memo.xp_disabled.is_some();
            memo.xp_disabled = Some(xp_disabled);
            if script.set_wrath_xp_user_disabled(xp_disabled) && had_prev {
                if xp_disabled {
                    script.fire_event("DISABLE_XP_GAIN", Vec::new());
                } else {
                    script.fire_event("ENABLE_XP_GAIN", Vec::new());
                }
            }
        }

        let expertise = player_raw.map_or((0, 0), |raw| {
            (
                raw.word_or_zero(PLAYER_EXPERTISE),
                raw.word_or_zero(PLAYER_OFFHAND_EXPERTISE),
            )
        });
        let shield_block = player_raw.map_or(0, |raw| raw.word_or_zero(PLAYER_SHIELD_BLOCK));
        let mut combat_stat_changed = false;
        if memo.expertise != Some(expertise) {
            let had_prev = memo.expertise.is_some();
            memo.expertise = Some(expertise);
            if script.set_wrath_player_expertise(expertise.0, expertise.1) && had_prev {
                combat_stat_changed = true;
            }
        }
        if memo.shield_block != Some(shield_block) {
            let had_prev = memo.shield_block.is_some();
            memo.shield_block = Some(shield_block);
            if script.set_wrath_player_shield_block(shield_block) && had_prev {
                combat_stat_changed = true;
            }
        }
        if combat_stat_changed {
            script.fire_event("COMBAT_RATING_UPDATE", Vec::new());
        }

        let facing = player_entity
            .and_then(|e| e.position.map(|p| p.o))
            .filter(|o| o.is_finite())
            .unwrap_or(0.0);
        let facing_bits = facing.to_bits();
        if memo.facing_bits != Some(facing_bits) {
            memo.facing_bits = Some(facing_bits);
            script.set_wrath_player_facing(facing);
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use benilla_protocol_wrath::gameplay::lfr_refund::{
        ItemRefundExtendedItem, ItemRefundInfoResponse, LfgLfrList, LfrGroupEntry,
        LfrPlayerCharInfo, LfrPlayerEntry,
    };
    use benilla_protocol_wrath::updates::{PositionSnapshot, RawFields, WrathEntity};
    use benilla_ui::script::UiScript;
    use bevy::ecs::system::RunSystemOnce;

    #[test]
    fn wrath_lfr_refund_feed_projects_lfr_list_refund_roles_ready_check_and_player_stats() {
        let mut world = World::new();
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script
            .run(
                r#"
                events = {}
                local f = CreateFrame("Frame")
                f:RegisterEvent("UPDATE_LFG_LIST")
                f:RegisterEvent("BAG_UPDATE")
                f:RegisterEvent("ROLE_CHANGED_INFORM")
                f:SetScript("OnEvent", function(_, ev)
                    events[#events + 1] = ev
                end)
                "#,
            )
            .unwrap();
        world.insert_non_send_resource(script);
        world.insert_resource(UiClock { ui_now: 100.0 });

        let player_guid = 0x101u64;
        let item_guid = 0x4000_0000_0000_0001u64;
        let mut view = WrathWorldView {
            phase: Some(Phase::InWorld),
            player_guid,
            session_epoch: 1,
            world_generation: 1,
            ..WrathWorldView::default()
        };
        let mut raw_fields = RawFields::default();
        raw_fields.set_word(PLAYER_EXPERTISE, 26);
        raw_fields.set_word(PLAYER_OFFHAND_EXPERTISE, 22);
        raw_fields.set_word(PLAYER_SHIELD_BLOCK, 1940);
        view.entities.insert(
            player_guid,
            WrathEntity {
                position: Some(PositionSnapshot {
                    x: 0.0,
                    y: 0.0,
                    z: 0.0,
                    o: 2.25,
                }),
                player_fields: Some(raw_fields),
                ..WrathEntity::default()
            },
        );
        view.lfr_refund.apply_lfr_list(LfgLfrList {
            lfg_type: 2,
            dungeon_id: 258,
            updated: true,
            groups: vec![LfrGroupEntry {
                guid: 0x1F00_0000_0000_0001,
                flags: 0x03,
                comment: Some("ICC 10".into()),
                roles_needed: Some([1, 1, 3]),
                instance_guid: 0,
                encounter_mask: 0b0101,
            }],
            players: vec![LfrPlayerEntry {
                guid: player_guid,
                flags: 0x3F,
                char_info: Some(LfrPlayerCharInfo {
                    level: 80,
                    class_id: 2,
                    race_id: 1,
                    talents: [0, 51, 20],
                    armor: 28000,
                    spell_damage: 400,
                    spell_heal: 400,
                    crit_melee: 200,
                    crit_ranged: 100,
                    crit_spell: 150,
                    mp5: 120.0,
                    mp5_combat: 80.0,
                    attack_power: 3500,
                    agility: 450,
                    max_health: 42000,
                    max_power: 8000,
                    free_talent_points: 0,
                    avg_item_level: 251.5,
                    defense_rating: 545,
                    dodge_rating: 600,
                    block_rating: 400,
                    parry_rating: 500,
                    haste_rating: 200,
                    expertise_rating: 26.0,
                }),
                comment: Some("MT".into()),
                is_leader: Some(true),
                group_guid: Some(0x1F00_0000_0000_0001),
                roles: Some(0x03),
                area_id: Some(4395),
                status: Some(1),
                instance_guid: 0,
                encounter_mask: 0b0101,
            }],
        });
        view.lfr_refund.apply_item_refund_info(
            ItemRefundInfoResponse {
                item_guid,
                money_cost: 50_000,
                honor_point_cost: 0,
                arena_point_cost: 0,
                extended_items: [
                    ItemRefundExtendedItem {
                        item_id: 49426,
                        count: 60,
                    },
                    ItemRefundExtendedItem::default(),
                    ItemRefundExtendedItem::default(),
                    ItemRefundExtendedItem::default(),
                    ItemRefundExtendedItem::default(),
                ],
                unk_word: 0,
                time_left_secs: 3600,
            },
            100.0,
        );
        view.lfr_refund
            .apply_group_roles(player_guid, 0x06, &[]);
        view.lfr_refund
            .apply_ready_check(player_guid, Some(true), false);
        world.insert_resource(view);

        world.run_system_once(feed).unwrap();
        let script = world.non_send_resource::<UiScript>();
        let (total, shown): (i64, i64) = script.eval("return SearchLFGGetNumResults()").unwrap();
        assert_eq!((total, shown), (1, 1));
        let (mh, oh): (i64, i64) = script.eval("return GetExpertise()").unwrap();
        assert_eq!((mh, oh), (26, 22));
        let sb: i64 = script.eval("return GetShieldBlock()").unwrap();
        assert_eq!(sb, 1940);
        let facing: f64 = script.eval("return GetPlayerFacing()").unwrap();
        assert!((facing - 2.25).abs() < 1e-4);
        let log: String = script.eval("return table.concat(events, '|')").unwrap();
        assert!(log.contains("UPDATE_LFG_LIST"));
        assert!(log.contains("BAG_UPDATE"));
        assert!(log.contains("ROLE_CHANGED_INFORM"));
    }
}
