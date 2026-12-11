//! The pure wire→state reducer: `SMSG_UPDATE_OBJECT` (0x0A9) and its compressed form
//! (0x1F6, `UpdateData` compression) into GUID-keyed typed state. Same ordered inputs, same
//! state — no clocks, no I/O, no scheduling dependence; replay (H2) reduces through this
//! exact code. GUID identity is the map key and survives despawn/recreate as a generation
//! count, never an entity-id swap.

use std::collections::BTreeMap;
use std::io::Read;

use anyhow::{bail, Context, Result};

use crate::opcode;
use crate::updates::{movement_block, values_block, MovementSnapshot, Reader};

/// Hard cap on the inflated size of one compressed update packet: server-side, one buffered
/// send never exceeds 65536 bytes per write, so 1 MiB leaves orders of magnitude of headroom
/// while staying far below any decompression-bomb risk.
pub const MAX_INFLATED_UPDATE_BYTES: usize = 1024 * 1024;

/// What one packet did to the world state, in arrival order.
#[derive(Clone, Debug, PartialEq)]
pub enum ChangeEvent {
    Created { guid: u64 },
    Updated { guid: u64 },
    Moved { guid: u64 },
    Removed { guid: u64 },
}

/// One visible aura slot as 12340's `AuraApplication::BuildUpdatePacket` writes it
/// (`SpellAuras.cpp:187-218`): slot, spell id (0 for removal), effect/caster/duration flags,
/// caster level, stack-or-charges, the caster guid unless `AFLAG_CASTER`, and the two durations
/// when `AFLAG_DURATION`. The 1.12 bar has no casters or durations in its descriptor; the
/// translation keeps the fields it can carry.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct AuraSlot {
    pub slot: u8,
    pub spell_id: u32,
    pub flags: u8,
    pub level: u8,
    pub charges: u8,
    /// 0 when the packet omits the caster (`AFLAG_CASTER`): the aura belongs to the target.
    pub caster: u64,
    pub max_duration_ms: u32,
    pub duration_ms: u32,
}

/// One aura application's receipt identity within an object generation. The revision is the
/// world's monotonic receipt sequence (a refresh, including an identical delta, advances it);
/// the clock is the packet-arrival wall time supplied by the session owner (0 = not supplied,
/// e.g. a clock-less reducer caller). `(generation, slot, revision)` identifies one observed
/// application/update of a slot.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct AuraReceipt {
    pub revision: u64,
    pub received_at_unix_ms: i64,
}

/// `AFLAG_CASTER` (`SpellAuraDefines.h:26-34`): the caster guid is omitted and the aura is the
/// target's own.
pub const AFLAG_CASTER: u8 = 0x08;
/// `AFLAG_DURATION`: `(max, remaining)` follow.
pub const AFLAG_DURATION: u8 = 0x20;

/// One parsed, not yet applied aura block. Parsing every block before applying any keeps a
/// malformed tail from leaving a partially applied packet in the authoritative world.
struct ParsedAuraBlock {
    slot: u8,
    /// `None` is the wire's removal row for this slot.
    aura: Option<AuraSlot>,
}

fn parse_aura_block(r: &mut Reader) -> Result<ParsedAuraBlock> {
    let slot = r.u8()?;
    let spell_id = r.u32()?;
    let aura = if spell_id == 0 {
        None
    } else {
        let flags = r.u8()?;
        let level = r.u8()?;
        let charges = r.u8()?;
        let caster = if flags & AFLAG_CASTER != 0 {
            0
        } else {
            r.packed_guid()?
        };
        let (max_duration_ms, duration_ms) = if flags & AFLAG_DURATION != 0 {
            (r.u32()?, r.u32()?)
        } else {
            (0, 0)
        };
        Some(AuraSlot {
            slot,
            spell_id,
            flags,
            level,
            charges,
            caster,
            max_duration_ms,
            duration_ms,
        })
    };
    Ok(ParsedAuraBlock { slot, aura })
}

/// One tracked object: raw u32 update fields plus the last movement snapshot.
#[derive(Clone, Debug, PartialEq)]
pub struct ObjectEntry {
    pub guid: u64,
    pub type_id: u8,
    pub fields: Vec<u32>,
    /// Which field indices any update mask delivered in this generation (one bit per u32
    /// field index); cleared on create. The basis for unknown-vs-zero semantics below.
    delivered: Vec<u64>,
    pub movement: Option<MovementSnapshot>,
    transport: Option<(u64, i8)>,
    vehicle_id: Option<u32>,
    /// The visible aura slots from `SMSG_AURA_UPDATE[_ALL]`, sorted by slot. 12340 sends auras
    /// as packets rather than descriptor fields.
    pub auras: Vec<AuraSlot>,
    /// Whether an aura packet for this GUID has been received in this generation. A create
    /// starts `false`: an empty slot vector then means "not observed", not "observed empty".
    /// `SMSG_AURA_UPDATE_ALL` with only the target GUID (the server's forced empty snapshot)
    /// sets this `true` while leaving the list empty.
    pub auras_observed: bool,
    /// Per-slot receipt identity for the current applications, keyed by slot. Cleared with the
    /// slots on create and dropped with the object on removal; an entry exists only for a slot
    /// currently held and observed.
    pub aura_receipts: BTreeMap<u8, AuraReceipt>,
    /// Increments when this GUID is destroyed and created again — identity check for the
    /// despawn/recreate dance visibility does.
    pub generation: u32,
}

impl ObjectEntry {
    /// The transport this unit rides and its seat, from its last living movement block.
    pub fn transport(&self) -> Option<(u64, i8)> {
        self.transport
    }

    fn apply_movement(&mut self, mut snapshot: MovementSnapshot) -> bool {
        // A GameObject's world rotation is set at spawn; a block without it keeps the one held.
        if snapshot.world_rotation.is_none() {
            snapshot.world_rotation = self.movement.as_ref().and_then(|m| m.world_rotation);
        }
        let mut changed = self
            .movement
            .as_ref()
            .is_none_or(|prev| !prev.observation_equivalent(&snapshot));
        if snapshot.update_flags & crate::updates::update_flags::LIVING != 0 {
            changed |= self.transport != snapshot.transport;
            self.transport = snapshot.transport;
        }
        if let Some(id) = snapshot.vehicle_id {
            changed |= self.set_vehicle_id(id);
        }
        self.movement = Some(snapshot);
        changed
    }

    fn set_vehicle_id(&mut self, id: u32) -> bool {
        let kit = (id != 0).then_some(id);
        std::mem::replace(&mut self.vehicle_id, kit) != kit
    }

    /// A u32 field by index.
    ///
    /// Semantics (established, matching the stock client): the real client zero-initializes
    /// its field array at object creation and then applies delivered mask values, so an
    /// undelivered field reads as zero there too. `field()` returns that client-visible view;
    /// `None` only before any create/values block ever touched this GUID.
    ///
    /// For honest unknown-versus-zero distinction (export surfaces must not present a
    /// never-delivered zero as an observed zero), check [`ObjectEntry::field_delivered`].
    pub fn field(&self, index: u16) -> Option<u32> {
        self.fields.get(index as usize).copied()
    }

    /// Whether any update mask delivered this field index in the current generation. A field
    /// that is `Some(0)` with `field_delivered == false` is a client-view zero, not an
    /// observed zero.
    pub fn field_delivered(&self, index: u16) -> bool {
        let (word, bit) = (index as usize / 64, index as usize % 64);
        self.delivered
            .get(word)
            .is_some_and(|w| w & (1 << bit) != 0)
    }
    /// Two adjacent fields as the 64-bit GUID the object writes for itself
    /// (`fields[OBJECT_FIELD_GUID] | fields[+1] << 32`).
    pub fn self_guid(&self, index: u16) -> Option<u64> {
        Some(self.field(index)? as u64 | (self.field(index + 1)? as u64) << 32)
    }
}

/// A passenger's replicated seat in a held vehicle.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct VehicleAttachment {
    pub base_guid: u64,
    pub vehicle_id: u32,
    pub seat_index: u8,
}

/// The replicated world: GUID-keyed, iteration-ordered for deterministic snapshots.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct WorldState {
    objects: BTreeMap<u64, ObjectEntry>,
    /// Highest generation reached per GUID that is not currently present.
    tombstones: BTreeMap<u64, u32>,
    /// Monotonic receipt sequence for aura application/update edges. Starts at 1 so a receipt
    /// revision is never 0 (0 is reserved for "no receipt").
    aura_receipt_seq: u64,
}

impl WorldState {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn get(&self, guid: u64) -> Option<&ObjectEntry> {
        self.objects.get(&guid)
    }

    /// A passenger's seat and kit. An ordinary map transport has no vehicle kit.
    pub fn seated_vehicle(&self, passenger: u64) -> Option<VehicleAttachment> {
        let (base, seat) = self.get(passenger)?.transport?;
        if !(0..8).contains(&seat) || base == 0 || base == passenger {
            return None;
        }
        Some(VehicleAttachment {
            base_guid: base,
            vehicle_id: self.get(base)?.vehicle_id?,
            seat_index: seat as u8,
        })
    }

    pub(crate) fn apply_vehicle_id(&mut self, guid: u64, id: u32) -> bool {
        self.objects
            .get_mut(&guid)
            .is_some_and(|entry| entry.set_vehicle_id(id))
    }

    pub fn len(&self) -> usize {
        self.objects.len()
    }

    pub fn is_empty(&self) -> bool {
        self.objects.is_empty()
    }

    pub fn iter(&self) -> impl Iterator<Item = (&u64, &ObjectEntry)> {
        self.objects.iter()
    }

    /// Reduce one world packet into the state, returning what changed.
    pub fn reduce(&mut self, opcode: u16, payload: &[u8]) -> Result<Vec<ChangeEvent>> {
        Ok(self.reduce_changed(opcode, payload)?.0)
    }

    /// Reduce one world packet with the packet-arrival wall clock, returning the change events
    /// and whether observation-relevant state changed. Acquisition stays in the session owner:
    /// the reducer receives the timestamp as data, so the reduction is replayable.
    pub fn reduce_changed_at(
        &mut self,
        opcode: u16,
        payload: &[u8],
        received_at_unix_ms: i64,
    ) -> Result<(Vec<ChangeEvent>, bool)> {
        match opcode {
            opcode::SMSG_UPDATE_OBJECT => self.reduce_update_object(payload),
            opcode::SMSG_AURA_UPDATE | opcode::SMSG_AURA_UPDATE_ALL => self.reduce_aura_update(
                payload,
                opcode == opcode::SMSG_AURA_UPDATE_ALL,
                received_at_unix_ms,
            ),
            other => self.reduce_changed(other, payload),
        }
    }

    /// Reduce one world packet, returning the change events and whether
    /// observation-relevant state changed (a movement block that only advanced its wire
    /// timestamp, or an identical values rewrite, is not a state change). Clock-less form for
    /// callers that do not track aura receipt times; the aura receipt clock is 0.
    pub fn reduce_changed(
        &mut self,
        opcode: u16,
        payload: &[u8],
    ) -> Result<(Vec<ChangeEvent>, bool)> {
        match opcode {
            opcode::SMSG_UPDATE_OBJECT => self.reduce_update_object(payload),
            opcode::SMSG_AURA_UPDATE | opcode::SMSG_AURA_UPDATE_ALL => {
                self.reduce_aura_update(payload, opcode == opcode::SMSG_AURA_UPDATE_ALL, 0)
            }
            opcode::SMSG_COMPRESSED_UPDATE_OBJECT => {
                // `WorldSocket.cpp:97-119`: u32 uncompressed size, then zlib of the plain
                // update-object payload — no inner opcode, no re-dispatch.
                //
                // Inflation is bounded twice: the declared size must sit under a hard cap
                // before decompression starts, and the stream is read at most one byte past
                // the declared size, so actual output exceeding the declaration (or a bomb
                // under a plausible header) can never allocate freely.
                let mut r = Reader::new(payload);
                let size = r.u32().context("compressed size")? as usize;
                if size > MAX_INFLATED_UPDATE_BYTES {
                    bail!(
                        "declared inflated size {size} exceeds the hard cap {MAX_INFLATED_UPDATE_BYTES}"
                    );
                }
                let mut raw = Vec::with_capacity(size.min(65536));
                flate2::read::ZlibDecoder::new(&payload[r.at..])
                    .take(size as u64 + 1)
                    .read_to_end(&mut raw)
                    .context("inflating compressed update")?;
                if raw.len() != size {
                    bail!(
                        "compressed update size mismatch: declared {size}, inflated {}",
                        raw.len()
                    );
                }
                self.reduce_update_object(&raw)
            }
            _ => Ok((Vec::new(), false)),
        }
    }

    fn reduce_update_object(&mut self, payload: &[u8]) -> Result<(Vec<ChangeEvent>, bool)> {
        let mut r = Reader::new(payload);
        let mut events = Vec::new();
        let mut changed = false;
        let blocks = r.u32().context("block count")?;
        for _ in 0..blocks {
            let block_type = r.u8().context("block type")?;
            match block_type {
                0 => {
                    // VALUES: packed guid, values.
                    let guid = r.packed_guid()?;
                    changed |= self.apply_values(guid, &mut r)?;
                    events.push(ChangeEvent::Updated { guid });
                }
                1 => {
                    // MOVEMENT: packed guid, one movement block.
                    let guid = r.packed_guid()?;
                    let snapshot = movement_block(&mut r)?;
                    changed |= self.apply_movement(guid, snapshot);
                    events.push(ChangeEvent::Moved { guid });
                }
                0xAA => {
                    // SMSG_DESTROY_OBJECT (`Object.cpp:278-286`): full u64 GUID (not packed)
                    // plus an on-death flag the reducer does not need.
                    let guid = r.u64().context("destroy guid")?;
                    let _on_death = r.u8().context("destroy on-death flag")?;
                    self.remove(guid, &mut events);
                    changed = true;
                }
                2 | 3 => {
                    // CREATE_OBJECT(2) / CREATE_OBJECT2(3): packed guid, type id, movement,
                    // values.
                    let guid = r.packed_guid()?;
                    let type_id = r.u8().context("object type id")?;
                    let snapshot = movement_block(&mut r)?;
                    let generation = if self.objects.contains_key(&guid) {
                        self.objects[&guid].generation
                    } else {
                        self.tombstones.get(&guid).copied().unwrap_or(0)
                    };
                    let entry = self.entry(guid, type_id);
                    // An aura or movement packet that outran this create made a placeholder
                    // with no type (`entry(guid, 0)`; a real create never carries type 0). The
                    // create names the type: kept at 0, the digest reads no unit or player
                    // field, and a login's own character arrives level 0, health 0, with no
                    // body (the 2026-12-11 "empty character").
                    let placeholder = entry.type_id == 0;
                    entry.type_id = type_id;
                    entry.generation = generation;
                    // A recreate starts from a clean field slate: the stock client
                    // zero-initializes at creation, and stale values from a previous
                    // generation must not leak into the new one.
                    entry.fields.clear();
                    entry.delivered.clear();
                    // A placeholder's auras were sent for this object, ahead of it: kept.
                    if !placeholder {
                        entry.auras.clear();
                        entry.auras_observed = false;
                        entry.aura_receipts.clear();
                    }
                    entry.transport = None;
                    entry.vehicle_id = None;
                    entry.apply_movement(snapshot);
                    self.apply_values(guid, &mut r)?;
                    events.push(ChangeEvent::Created { guid });
                }
                4 => {
                    // OUT_OF_RANGE_OBJECTS: u32 count, packed guids (`UpdateData.cpp:58-66`).
                    let count = r.u32().context("out-of-range count")?;
                    for _ in 0..count {
                        let guid = r.packed_guid()?;
                        self.remove(guid, &mut events);
                    }
                    changed = true;
                }
                other => bail!("unknown update block type {other}"),
            }
        }
        if !r.done() {
            bail!(
                "{} trailing bytes after the last update block",
                r.p.len() - r.at
            );
        }
        Ok((events, changed))
    }

    fn entry(&mut self, guid: u64, type_id: u8) -> &mut ObjectEntry {
        self.objects.entry(guid).or_insert_with(|| ObjectEntry {
            guid,
            type_id,
            fields: Vec::new(),
            delivered: Vec::new(),
            movement: None,
            transport: None,
            vehicle_id: None,
            auras: Vec::new(),
            auras_observed: false,
            aura_receipts: BTreeMap::new(),
            generation: 0,
        })
    }

    /// `SMSG_AURA_UPDATE` / `SMSG_AURA_UPDATE_ALL` (`SpellAuras.cpp:187-235`): a packed target
    /// guid, then one block per slot (`AURA_UPDATE_ALL` concatenates every visible slot). A
    /// block whose spell id is 0 removes the slot.
    ///
    /// The packet is an observation edge even when no slot value moves. `SMSG_AURA_UPDATE_ALL`
    /// enumerates the target's current visible set, so a GUID-only packet is an observed-empty
    /// set and an identical refresh is still a receipt; a delta is an edge on first receipt or
    /// any applied block. Each applied add/update gets a new receipt revision and arrival
    /// clock; removals drop the receipt. The edge advances the session revision so the
    /// digest/export carriers republish, independently of movement or payload equality.
    /// `SMSG_AURA_UPDATE_ALL` is a full snapshot: it enumerates the target's current visible
    /// set, so the entry's held slots and receipts are cleared before the packet's blocks apply
    /// and a slot omitted from the packet is gone (12340 `Unit::_UpdateAuras`). A plain
    /// `SMSG_AURA_UPDATE` stays a delta and never clears an unmentioned slot.
    fn reduce_aura_update(
        &mut self,
        payload: &[u8],
        full_snapshot: bool,
        received_at_unix_ms: i64,
    ) -> Result<(Vec<ChangeEvent>, bool)> {
        let mut r = Reader::new(payload);
        let guid = r.packed_guid()?;
        // Parse and validate every block before touching the world. A malformed later block
        // must not leave earlier blocks applied to the authoritative state.
        let mut blocks = Vec::new();
        while !r.done() {
            blocks.push(parse_aura_block(&mut r)?);
        }
        let first_observation = !self.entry(guid, 0).auras_observed;
        if full_snapshot {
            // Every block parsed, so a malformed tail above left the held set untouched. The
            // snapshot is the complete visible set: drop slots (and their receipts) it omits.
            let entry = self.entry(guid, 0);
            entry.auras.clear();
            entry.aura_receipts.clear();
        }
        let mut refreshed = false;
        for block in blocks {
            refreshed |= self.apply_aura_block(guid, block, received_at_unix_ms);
        }
        self.entry(guid, 0).auras_observed = true;
        let edge = refreshed || first_observation || full_snapshot;
        let mut events = Vec::new();
        if edge {
            events.push(ChangeEvent::Updated { guid });
        }
        Ok((events, edge))
    }

    /// Apply one pre-validated aura block. `state.aura == None` is the wire's removal row.
    fn apply_aura_block(
        &mut self,
        guid: u64,
        block: ParsedAuraBlock,
        received_at_unix_ms: i64,
    ) -> bool {
        let ParsedAuraBlock { slot, aura } = block;
        let receipt = aura.map(|_| {
            self.aura_receipt_seq = self.aura_receipt_seq.wrapping_add(1).max(1);
            AuraReceipt {
                revision: self.aura_receipt_seq,
                received_at_unix_ms,
            }
        });
        let entry = self.entry(guid, 0);
        match aura {
            Some(aura) => {
                // An identical block is a refresh: the application's receipt advances even
                // when every wire field matches the held value.
                match entry.auras.iter_mut().find(|held| held.slot == slot) {
                    Some(held) => *held = aura,
                    None => {
                        entry.auras.push(aura);
                        entry.auras.sort_by_key(|held| held.slot);
                    }
                }
                entry
                    .aura_receipts
                    .insert(slot, receipt.expect("add/update carries a receipt"));
                true
            }
            None => {
                let before = entry.auras.len();
                entry.auras.retain(|held| held.slot != slot);
                entry.aura_receipts.remove(&slot);
                entry.auras.len() != before
            }
        }
    }

    /// Apply one values block; returns whether observation-relevant state changed. Two kinds
    /// of change count (Astra R1):
    ///
    /// 1. a delivered value differing from the stored field, and
    /// 2. a knowledge transition — a field index delivered for the first time in this
    ///    generation, even when its value equals the zero-filled padding that stood in for
    ///    it before. Without (2), a padded-but-undelivered zero becoming an explicitly
    ///    delivered zero (e.g. a higher-index field extending the vector while the target
    ///    low word stays undelivered) would silently keep `Unknown` semantics visible after
    ///    the source state became known.
    fn apply_values(&mut self, guid: u64, r: &mut Reader) -> Result<bool> {
        let updates = values_block(r)?;
        let entry = self.entry(guid, 0);
        let mut changed = false;
        for (index, value) in updates {
            let i = index as usize;
            let (word, bit) = (i / 64, i % 64);
            let known = entry
                .delivered
                .get(word)
                .is_some_and(|w| w & (1 << bit) != 0);
            if entry.fields.get(i) != Some(&value) || !known {
                changed = true;
            }
            if entry.fields.len() <= i {
                entry.fields.resize(i + 1, 0);
            }
            if entry.delivered.len() <= word {
                entry.delivered.resize(word + 1, 0);
            }
            entry.delivered[word] |= 1 << bit;
            entry.fields[i] = value;
        }
        Ok(changed)
    }

    /// Apply a standalone movement snapshot (e.g. `MSG_MOVE_TELEPORT`'s payload, which is
    /// not an update-block) to one GUID. Returns whether observation-relevant state changed.
    pub fn apply_movement(&mut self, guid: u64, snapshot: MovementSnapshot) -> bool {
        self.entry(guid, 0).apply_movement(snapshot)
    }

    /// Update an existing unit's transport association and any world-space spline endpoint.
    pub fn apply_monster_move(&mut self, mv: &crate::gameplay::MonsterMove) -> bool {
        let Some(entry) = self.objects.get_mut(&mv.guid) else {
            return false;
        };
        let transport_changed = entry.transport != mv.transport;
        entry.transport = mv.transport;
        if mv.transport.is_some() {
            // The transport variant's spline points are in the transport's local coordinates.
            return transport_changed;
        }
        let target_xyz = if mv.stop {
            mv.start
        } else {
            mv.path.last().copied().unwrap_or(mv.start)
        };
        let old_o = entry
            .movement
            .as_ref()
            .and_then(|m| m.position)
            .map_or(0.0, |p| p.o);
        let o = match mv.facing {
            crate::gameplay::MonsterFacing::Angle(a) => a,
            _ => old_o,
        };
        let next_pos = crate::updates::PositionSnapshot {
            x: target_xyz[0],
            y: target_xyz[1],
            z: target_xyz[2],
            o,
        };
        match entry.movement.as_mut() {
            Some(movement) => {
                let changed =
                    movement.position != Some(next_pos) || movement.create_spline.is_some();
                movement.position = Some(next_pos);
                movement.create_spline = None;
                changed || transport_changed
            }
            None => {
                entry.movement = Some(MovementSnapshot {
                    update_flags: crate::updates::update_flags::LIVING,
                    move_flags: 0,
                    extra_flags: 0,
                    time: 0,
                    position: Some(next_pos),
                    transport: None,
                    vehicle_id: None,
                    speeds: None,
                    create_spline: None,
                    attack_target: None,
                    transport_progress: None,
                    world_rotation: None,
                    transport_offset: None,
                });
                true
            }
        }
    }

    fn remove(&mut self, guid: u64, events: &mut Vec<ChangeEvent>) {
        if let Some(entry) = self.objects.remove(&guid) {
            // The GUID stays meaningful across a recreate: remember how many lives it has had.
            self.tombstones.insert(guid, entry.generation + 1);
            events.push(ChangeEvent::Removed { guid });
        }
    }

    /// GUID generations seen so far (despawn/recreate identity).
    pub fn generation_of(&self, guid: u64) -> u32 {
        self.objects
            .get(&guid)
            .map(|e| e.generation)
            .or_else(|| self.tombstones.get(&guid).copied())
            .unwrap_or(0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::fields;

    /// Test-side encoder mirroring the server's writers — an independent construction, so a
    /// shared parse/encode defect cannot pass silently (the F12 rule).
    fn pack_guid(guid: u64) -> Vec<u8> {
        let mut mask = 0u8;
        let mut bytes = Vec::new();
        for i in 0..8 {
            let b = (guid >> (i * 8)) as u8;
            if b != 0 {
                mask |= 1 << i;
                bytes.push(b);
            }
        }
        let mut out = vec![mask];
        out.extend_from_slice(&bytes);
        out
    }

    fn u16b(v: u16) -> Vec<u8> {
        v.to_le_bytes().to_vec()
    }
    fn u32b(v: u32) -> Vec<u8> {
        v.to_le_bytes().to_vec()
    }

    fn values_wire(values: &[(u16, u32)]) -> Vec<u8> {
        let words = values
            .iter()
            .map(|(i, _)| *i as usize / 32 + 1)
            .max()
            .unwrap_or(1);
        let mut mask = vec![0u32; words];
        for (i, _) in values {
            mask[*i as usize / 32] |= 1u32 << (*i % 32);
        }
        let mut p = vec![words as u8];
        for w in &mask {
            p.extend(u32b(*w));
        }
        for (_, v) in values {
            p.extend(u32b(*v));
        }
        p
    }

    fn stationary_create(guid: u64, type_id: u8, x: f32, values: &[(u16, u32)]) -> Vec<u8> {
        let mut p = u32b(1); // one block
        p.push(3); // CREATE_OBJECT2
        p.extend(pack_guid(guid));
        p.push(type_id);
        p.extend(u16b(crate::updates::update_flags::STATIONARY_POSITION));
        p.extend(x.to_le_bytes());
        p.extend(2.0f32.to_le_bytes());
        p.extend(3.0f32.to_le_bytes());
        p.extend(0.5f32.to_le_bytes());
        p.extend(values_wire(values));
        p
    }

    fn values_update(guid: u64, values: &[(u16, u32)]) -> Vec<u8> {
        let mut p = u32b(1);
        p.push(0); // VALUES
        p.extend(pack_guid(guid));
        p.extend(values_wire(values));
        p
    }

    fn out_of_range(guids: &[u64]) -> Vec<u8> {
        let mut p = u32b(1);
        p.push(4);
        p.extend(u32b(guids.len() as u32));
        for g in guids {
            p.extend(pack_guid(*g));
        }
        p
    }

    /// One `SMSG_AURA_UPDATE[_ALL]` block: slot, spell id, then the flags' optional tail.
    fn aura_block(slot: u8, spell_id: u32, flags: u8, level: u8, charges: u8) -> Vec<u8> {
        let mut p = vec![slot];
        p.extend(u32b(spell_id));
        if spell_id != 0 {
            p.push(flags);
            p.push(level);
            p.push(charges);
            if flags & AFLAG_CASTER == 0 {
                p.extend(pack_guid(0x77));
            }
            if flags & AFLAG_DURATION != 0 {
                p.extend(u32b(10_000));
                p.extend(u32b(5_000));
            }
        }
        p
    }

    fn aura_packet(guid: u64, blocks: &[Vec<u8>]) -> Vec<u8> {
        let mut p = pack_guid(guid);
        for block in blocks {
            p.extend_from_slice(block);
        }
        p
    }

    #[test]
    fn create_carries_values_and_movement() {
        let guid = 0x0000_0001_0000_0042u64;
        let payload = stationary_create(
            guid,
            crate::updates::type_id::PLAYER,
            -8913.0,
            &[
                (fields::OBJECT_FIELD_GUID, 0x42),
                (fields::OBJECT_FIELD_GUID + 1, 1),
                (fields::UNIT_FIELD_HEALTH, 58),
                (fields::UNIT_FIELD_LEVEL, 1),
            ],
        );
        let mut state = WorldState::new();
        let events = state.reduce(opcode::SMSG_UPDATE_OBJECT, &payload).unwrap();
        assert_eq!(events, vec![ChangeEvent::Created { guid }]);
        let entry = state.get(guid).unwrap();
        assert_eq!(entry.type_id, crate::updates::type_id::PLAYER);
        assert_eq!(entry.field(fields::UNIT_FIELD_HEALTH), Some(58));
        assert_eq!(entry.self_guid(fields::OBJECT_FIELD_GUID), Some(guid));
        let pos = entry.movement.as_ref().unwrap().position.as_ref().unwrap();
        assert_eq!(pos.x, -8913.0);
        assert_eq!(pos.o, 0.5);
    }

    /// An aura update that outruns its object's create leaves a typeless placeholder; the create
    /// must type it, or the self player loads with no level, health or body.
    #[test]
    fn a_create_after_an_early_aura_update_takes_its_type_and_keeps_the_auras() {
        let guid = 0x1520u64;
        let mut state = WorldState::new();
        state
            .reduce(
                opcode::SMSG_AURA_UPDATE,
                &aura_packet(guid, &[aura_block(0, 465, AFLAG_CASTER, 70, 1)]),
            )
            .unwrap();
        assert_eq!(state.get(guid).unwrap().type_id, 0);
        state
            .reduce(
                opcode::SMSG_UPDATE_OBJECT,
                &stationary_create(
                    guid,
                    crate::updates::type_id::PLAYER,
                    1.0,
                    &[(fields::UNIT_FIELD_LEVEL, 70)],
                ),
            )
            .unwrap();
        let entry = state.get(guid).unwrap();
        assert_eq!(entry.type_id, crate::updates::type_id::PLAYER);
        assert_eq!(entry.field(fields::UNIT_FIELD_LEVEL), Some(70));
        assert_eq!(
            entry.auras.len(),
            1,
            "the early aura belongs to this object"
        );
    }

    #[test]
    fn values_update_changes_only_masked_fields() {
        let guid = 7;
        let mut state = WorldState::new();
        state
            .reduce(
                opcode::SMSG_UPDATE_OBJECT,
                &stationary_create(guid, 3, 1.0, &[(fields::UNIT_FIELD_HEALTH, 100)]),
            )
            .unwrap();
        state
            .reduce(
                opcode::SMSG_UPDATE_OBJECT,
                &values_update(guid, &[(fields::UNIT_FIELD_HEALTH, 42)]),
            )
            .unwrap();
        assert_eq!(
            state.get(guid).unwrap().field(fields::UNIT_FIELD_HEALTH),
            Some(42)
        );
    }

    #[test]
    fn guid_survives_destroy_and_recreate_with_a_generation() {
        let guid = 0xAA;
        let mut state = WorldState::new();
        state
            .reduce(
                opcode::SMSG_UPDATE_OBJECT,
                &stationary_create(guid, 3, 1.0, &[]),
            )
            .unwrap();
        assert_eq!(state.generation_of(guid), 0);
        let events = state
            .reduce(opcode::SMSG_UPDATE_OBJECT, &out_of_range(&[guid]))
            .unwrap();
        assert_eq!(events, vec![ChangeEvent::Removed { guid }]);
        assert!(state.get(guid).is_none());
        assert_eq!(state.generation_of(guid), 1);
        state
            .reduce(
                opcode::SMSG_UPDATE_OBJECT,
                &stationary_create(guid, 3, 2.0, &[]),
            )
            .unwrap();
        let entry = state.get(guid).unwrap();
        assert_eq!(
            entry.generation, 1,
            "recreate inherits the tombstone generation"
        );
        assert_eq!(
            entry
                .movement
                .as_ref()
                .unwrap()
                .position
                .as_ref()
                .unwrap()
                .x,
            2.0
        );
    }

    #[test]
    fn reduction_is_deterministic_for_the_same_ordered_inputs() {
        let guid = 0x1234;
        let inputs = vec![
            stationary_create(guid, 3, 5.0, &[(fields::UNIT_FIELD_HEALTH, 90)]),
            values_update(guid, &[(fields::UNIT_FIELD_HEALTH, 75)]),
            out_of_range(&[guid]),
            stationary_create(guid, 3, 6.0, &[(fields::UNIT_FIELD_HEALTH, 80)]),
        ];
        let mut runs = Vec::new();
        for _ in 0..3 {
            let mut state = WorldState::new();
            let mut events = Vec::new();
            for payload in &inputs {
                events.extend(state.reduce(opcode::SMSG_UPDATE_OBJECT, payload).unwrap());
            }
            runs.push((state, events));
        }
        assert!(runs[0] == runs[1] && runs[1] == runs[2]);
    }

    #[test]
    fn compressed_update_inflates_and_reduces() {
        let guid = 9;
        let payload = stationary_create(guid, 3, 1.0, &[(fields::UNIT_FIELD_HEALTH, 33)]);
        let mut z = flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::default());
        std::io::Write::write_all(&mut z, &payload).unwrap();
        let compressed = z.finish().unwrap();
        let mut packet = (payload.len() as u32).to_le_bytes().to_vec();
        packet.extend_from_slice(&compressed);
        let mut state = WorldState::new();
        state
            .reduce(opcode::SMSG_COMPRESSED_UPDATE_OBJECT, &packet)
            .unwrap();
        assert_eq!(
            state.get(guid).unwrap().field(fields::UNIT_FIELD_HEALTH),
            Some(33)
        );
    }

    #[test]
    fn trailing_bytes_are_rejected() {
        let mut payload = stationary_create(3, 3, 1.0, &[]);
        payload.push(0xEE);
        let mut state = WorldState::new();
        assert!(state.reduce(opcode::SMSG_UPDATE_OBJECT, &payload).is_err());
    }

    #[test]
    fn an_aura_update_all_replaces_the_held_set_but_a_delta_merges() {
        let guid = 0xABC;
        let mut state = WorldState::new();
        state
            .reduce(
                opcode::SMSG_UPDATE_OBJECT,
                &stationary_create(guid, crate::updates::type_id::PLAYER, 1.0, &[]),
            )
            .unwrap();

        // A full snapshot carrying slots 0 and 2.
        state
            .reduce(
                opcode::SMSG_AURA_UPDATE_ALL,
                &aura_packet(
                    guid,
                    &[
                        aura_block(0, 133, AFLAG_CASTER, 80, 1),
                        aura_block(2, 145, AFLAG_CASTER | AFLAG_DURATION, 80, 2),
                    ],
                ),
            )
            .unwrap();
        let entry = state.get(guid).unwrap();
        assert_eq!(
            entry.auras.iter().map(|a| a.slot).collect::<Vec<_>>(),
            vec![0, 2]
        );
        assert_eq!(entry.auras[1].max_duration_ms, 10_000);

        // A plain delta for slot 0 leaves slot 2 alone.
        state
            .reduce(
                opcode::SMSG_AURA_UPDATE,
                &aura_packet(guid, &[aura_block(0, 133, AFLAG_CASTER, 80, 1)]),
            )
            .unwrap();
        assert_eq!(state.get(guid).unwrap().auras.len(), 2);

        // The next full snapshot is the complete visible set: the omitted slot 2 is gone,
        // with its receipt.
        state
            .reduce(
                opcode::SMSG_AURA_UPDATE_ALL,
                &aura_packet(guid, &[aura_block(0, 133, AFLAG_CASTER, 80, 1)]),
            )
            .unwrap();
        let entry = state.get(guid).unwrap();
        assert_eq!(
            entry.auras.iter().map(|a| a.slot).collect::<Vec<_>>(),
            vec![0]
        );
        assert!(entry.aura_receipts.contains_key(&0));
        assert!(!entry.aura_receipts.contains_key(&2));

        // The server's forced empty snapshot is a GUID-only `_ALL`: observed empty.
        state
            .reduce(opcode::SMSG_AURA_UPDATE_ALL, &aura_packet(guid, &[]))
            .unwrap();
        let entry = state.get(guid).unwrap();
        assert!(entry.auras.is_empty());
        assert!(entry.aura_receipts.is_empty());
        assert!(entry.auras_observed);
    }
}
