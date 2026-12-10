from __future__ import annotations

import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parents[1] / "src"))

from wm_native import (
    FallbackNativeContextSnapshotLoader,
    NativeClientObservationLoader,
    Observation,
    ObservationStore,
    SourceHealth,
)

PLAYER_GUID = 12345


def _now_ms() -> int:
    return time.time_ns() // 1_000_000


def _health(*, player_guid: int = PLAYER_GUID, state: str = "in_world") -> SourceHealth:
    return SourceHealth.from_mapping(
        {
            "session_epoch": 7,
            "world_generation": 3,
            "player_guid": player_guid,
            "state": state,
            "last_server_packet_at_unix_ms": 1_000,
        }
    )


def _observation(*, observed_at: int, player_guid: int = PLAYER_GUID) -> Observation:
    return Observation.from_mapping(
        {
            "schema_version": "wm.native.observation.v2.1",
            "session_epoch": 7,
            "world_generation": 3,
            "player_guid": player_guid,
            "sequence": 1,
            "state_revision": 1,
            "observed_at_unix_ms": observed_at,
            "exported_at_unix_ms": observed_at,
            "client_uptime_ms": 1,
            "map_id": 0,
            "zone_id": None,
            "area_id": None,
            "position_observed_at_unix_ms": observed_at,
            "position": {"x": 1.0, "y": 2.0, "z": 3.0, "orientation": 0.5},
            "target": {"state": "unknown"},
            "visibility": {
                "complete": False,
                "total_guid_count": 3,
                "guids": [200, 300],
            },
        }
    )


def _store_with_observation(*, max_age_ms: int = 5_000) -> ObservationStore:
    store = ObservationStore(
        max_age_ms=max_age_ms,
        max_future_skew_ms=10_000,
        allowed_player_guid=PLAYER_GUID,
    )
    now = _now_ms()
    store.update_health(_health())
    store.accept(_observation(observed_at=now - 10), now_ms=now)
    return store


class _FixedLoader:
    def __init__(self, snapshot: dict[str, object] | None) -> None:
        self.snapshot = snapshot
        self.calls = 0

    def load_latest(self, *, player_guid: int) -> dict[str, object] | None:
        self.calls += 1
        return self.snapshot


def test_native_loader_exposes_a_fresh_accepted_snapshot() -> None:
    loader = NativeClientObservationLoader(_store_with_observation())
    snapshot = loader.load_latest(player_guid=PLAYER_GUID)
    assert snapshot is not None
    assert snapshot["source"] == "benilla-wm-native"
    assert snapshot["player_guid"] == PLAYER_GUID
    payload = snapshot["payload"]
    assert payload["target"] == {"state": "unknown"}
    assert payload["visibility"]["complete"] is False
    assert payload["visibility"]["total_guid_count"] == 3


def test_native_loader_hides_a_wrong_player_snapshot() -> None:
    loader = NativeClientObservationLoader(_store_with_observation())
    assert loader.load_latest(player_guid=PLAYER_GUID + 1) is None


def test_native_loader_hides_an_expired_snapshot() -> None:
    store = ObservationStore(
        max_age_ms=50,
        max_future_skew_ms=10_000,
        allowed_player_guid=PLAYER_GUID,
    )
    now = _now_ms()
    store.update_health(_health())
    store.accept(_observation(observed_at=now - 1_000), now_ms=now)
    assert store.status_for(PLAYER_GUID).state == "stale"
    loader = NativeClientObservationLoader(store)
    assert loader.load_latest(player_guid=PLAYER_GUID) is None


def test_native_loader_hides_a_disconnected_snapshot() -> None:
    store = _store_with_observation()
    loader = NativeClientObservationLoader(store)
    assert loader.load_latest(player_guid=PLAYER_GUID) is not None
    store.invalidate("disconnect")
    assert loader.load_latest(player_guid=PLAYER_GUID) is None


def test_fallback_loader_prefers_native_and_keeps_the_db_snapshot() -> None:
    native = _FixedLoader({"source": "native"})
    database = _FixedLoader({"source": "database"})
    loader = FallbackNativeContextSnapshotLoader(primary=native, fallback=database)

    assert loader.load_latest(player_guid=PLAYER_GUID) == {"source": "native"}
    assert database.calls == 0

    native.snapshot = None
    assert loader.load_latest(player_guid=PLAYER_GUID) == {"source": "database"}
    assert database.calls == 1
