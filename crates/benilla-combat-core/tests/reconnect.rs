//! Behavioural tests for `CombatCore::reconnect` (issue 27, acceptance 4).
//!
//! The ticket named `crates/benilla-combat-core/src/core.rs` as owned by another
//! agent and asked for the reconnect test to be handed off. This integration
//! test covers the same acceptance through the crate's public surface without
//! editing that file: the buffer, deferred inputs and gesture are observable
//! through `buffered_dodge`, `pending_inputs` and the gesture outcome of the
//! next submitted frame.

use benilla_combat_core::{
    ActionRevision, CombatConfig, CombatCore, CombatError, CombatEvent, DodgeButton, DodgeResult,
    DodgeSpec, EnemySpec, GestureOutcome, InputFrame, PlayerId, PlayerPhase, Sequence,
    SessionEpoch, StaminaConfig, TickRate, TickWindow, Ticks,
};

fn config() -> CombatConfig {
    CombatConfig {
        tick_rate: TickRate::new(20).expect("a valid tick rate"),
        player_max_hp: 100,
        dodge: DodgeSpec {
            revision: ActionRevision(1),
            total_ticks: 10,
            input_from_tick: 0,
            dodge_from_tick: 0,
            cancel_dodge_from_tick: 5,
            cancel_move_from_tick: 5,
            iframes: TickWindow::new(1, 3).expect("a non-empty window"),
            stamina_cost: 10,
        },
        stamina: StaminaConfig {
            max: 100,
            regen_per_tick: 1,
            regen_delay_ticks: 1,
        },
        enemy: EnemySpec {
            max_hp: 100,
            windup_ticks: 5,
            active_ticks: 1,
            recovery_ticks: 5,
            damage: 10,
        },
        sprint_hold_ticks: 5,
        input_buffer_ttl_ticks: 20,
        interrupt_recovery_ticks: 5,
        max_input_lead_ticks: 10,
        max_sequence_gap: 5,
    }
}

fn frame(session: u64, player: u64, sequence: u64, tick: u64, dodge: DodgeButton) -> InputFrame {
    InputFrame {
        session: SessionEpoch(session),
        player: PlayerId(player),
        sequence: Sequence(sequence),
        tick: Ticks(tick),
        action_revision: ActionRevision(1),
        dodge,
    }
}

const PRESS: DodgeButton = DodgeButton {
    pressed: true,
    held: true,
    released: false,
};
const RELEASE: DodgeButton = DodgeButton {
    pressed: false,
    held: false,
    released: true,
};

/// A reconnect clears the one-slot dodge buffer, the deferred input queue and the
/// half-finished press gesture, and restores both actors on the new epoch.
#[test]
fn reconnect_clears_buffer_pending_and_gesture() {
    let mut core = CombatCore::new(config(), SessionEpoch(1), PlayerId(7), Ticks(0))
        .expect("the test configuration is valid");

    let out = core
        .submit(frame(1, 7, 1, 0, PRESS))
        .expect("the press is accepted");
    assert_eq!(out.input.gesture, GestureOutcome::Pressed);

    core.advance_to(Ticks(1)).expect("advance to the release");
    let out = core
        .submit(frame(1, 7, 2, 1, RELEASE))
        .expect("the release is accepted");
    assert!(
        matches!(out.input.dodge, DodgeResult::Started { .. }),
        "a short release in a ready state starts the dodge: {:?}",
        out.input.dodge
    );

    // A second short release while the dodge is still inside its cancel window is
    // buffered rather than started.
    core.advance_to(Ticks(2))
        .expect("advance to the second press");
    core.submit(frame(1, 7, 3, 2, PRESS))
        .expect("the second press is accepted");
    core.advance_to(Ticks(3))
        .expect("advance to the second release");
    let out = core
        .submit(frame(1, 7, 4, 3, RELEASE))
        .expect("the second release is accepted");
    assert!(
        matches!(out.input.dodge, DodgeResult::Buffered { .. }),
        "the busy dodge buffers the request: {:?}",
        out.input.dodge
    );
    assert!(
        core.buffered_dodge().is_some(),
        "the buffer holds the request"
    );

    // A future-tick frame waits in the pending queue.
    let out = core
        .submit(frame(1, 7, 5, 6, DodgeButton::default()))
        .expect("the future frame is accepted");
    assert!(out.deferred, "a future tick is deferred");
    assert_eq!(core.pending_inputs(), 1);

    let event = core
        .reconnect(SessionEpoch(2), PlayerId(8), Ticks(3))
        .expect("a newer epoch reconnects");
    assert_eq!(
        event,
        CombatEvent::Reconnected {
            at: Ticks(3),
            session: SessionEpoch(2),
            player: PlayerId(8),
        }
    );
    assert_eq!(core.session(), SessionEpoch(2));
    assert_eq!(core.player_id(), PlayerId(8));
    assert_eq!(core.now(), Ticks(3));
    assert_eq!(core.last_sequence(), None, "the old sequence is dropped");
    assert!(core.buffered_dodge().is_none(), "the buffer is cleared");
    assert_eq!(core.pending_inputs(), 0, "the pending queue is cleared");

    let snapshot = core.snapshot();
    assert_eq!(snapshot.player_hp, 100, "the player is restored");
    assert_eq!(snapshot.player_phase, PlayerPhase::Ready);
    assert_eq!(
        (snapshot.enemy_hp, snapshot.enemy_max_hp),
        (100, 100),
        "the enemy is restored"
    );

    // The press before the reconnect is gone: a release now has no matching press.
    let out = core
        .submit(frame(2, 8, 1, 3, RELEASE))
        .expect("the release after the reconnect is accepted");
    assert_eq!(
        out.input.gesture,
        GestureOutcome::IgnoredRelease,
        "the gesture was reset, not carried into the new epoch"
    );
}

/// An equal or older epoch is refused with `SessionNotAdvanced`, and a newer epoch
/// still cannot move time backwards.
#[test]
fn reconnect_rejects_stale_epoch() {
    let mut core = CombatCore::new(config(), SessionEpoch(2), PlayerId(8), Ticks(5))
        .expect("the test configuration is valid");

    let err = core
        .reconnect(SessionEpoch(2), PlayerId(9), Ticks(5))
        .expect_err("an equal epoch is refused");
    assert_eq!(
        err,
        CombatError::SessionNotAdvanced {
            previous: SessionEpoch(2),
            requested: SessionEpoch(2),
        }
    );

    let err = core
        .reconnect(SessionEpoch(1), PlayerId(9), Ticks(5))
        .expect_err("an older epoch is refused");
    assert_eq!(
        err,
        CombatError::SessionNotAdvanced {
            previous: SessionEpoch(2),
            requested: SessionEpoch(1),
        }
    );

    let err = core
        .reconnect(SessionEpoch(3), PlayerId(9), Ticks(4))
        .expect_err("time cannot go backwards");
    assert_eq!(
        err,
        CombatError::TimeWentBackwards {
            now: Ticks(5),
            requested: Ticks(4),
        }
    );

    let event = core
        .reconnect(SessionEpoch(3), PlayerId(9), Ticks(5))
        .expect("a newer epoch at the current tick reconnects");
    assert_eq!(
        event,
        CombatEvent::Reconnected {
            at: Ticks(5),
            session: SessionEpoch(3),
            player: PlayerId(9),
        }
    );
}
