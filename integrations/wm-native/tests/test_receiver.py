from __future__ import annotations

import json
import socket
import struct
import sys
import time
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).parents[1] / "src"))

from wm_native import Observation, ObservationServer, ObservationStore
from wm_native.constants import (
    OBSERVATION_SCHEMA_VERSION,
    PROTOCOL_NAME,
    PROTOCOL_VERSION,
)
from wm_native.errors import ObservationRejected
from wm_native.protocol import encode_frame

TOKEN = "receiver-test-token"
PLAYER_GUID = 12345


def _frame_payload(frame: dict[str, object]) -> bytes:
    return encode_frame(frame)


def _recv_frame(client: socket.socket) -> dict[str, object]:
    header = _recv_exact(client, 4)
    size = struct.unpack(">I", header)[0]
    return json.loads(_recv_exact(client, size))


def _recv_exact(client: socket.socket, size: int) -> bytes:
    data = bytearray()
    while len(data) < size:
        chunk = client.recv(size - len(data))
        if not chunk:
            raise AssertionError("receiver closed before sending a complete frame")
        data.extend(chunk)
    return bytes(data)


def _hello() -> dict[str, object]:
    return {
        "type": "hello",
        "protocol": PROTOCOL_NAME,
        "protocol_version": PROTOCOL_VERSION,
        "schema_version": OBSERVATION_SCHEMA_VERSION,
        "token": TOKEN,
    }


def _health(*, state: str = "in_world") -> dict[str, object]:
    return {
        "type": "health",
        "health": {
            "session_epoch": 7,
            "world_generation": 3,
            "player_guid": PLAYER_GUID,
            "state": state,
            "last_server_packet_at_unix_ms": 1_000,
        },
    }


def _observation(
    *,
    sequence: int = 1,
    state_revision: int | None = None,
    observed_at: int = 1_000,
    position_observed_at: int | None = None,
) -> dict[str, object]:
    return {
        "type": "observation",
        "observation": {
            "schema_version": OBSERVATION_SCHEMA_VERSION,
            "session_epoch": 7,
            "world_generation": 3,
            "player_guid": PLAYER_GUID,
            "sequence": sequence,
            "state_revision": sequence if state_revision is None else state_revision,
            "observed_at_unix_ms": observed_at,
            "exported_at_unix_ms": observed_at,
            "client_uptime_ms": sequence,
            "map_id": 0,
            "zone_id": None,
            "area_id": None,
            "position_observed_at_unix_ms": (
                observed_at if position_observed_at is None else position_observed_at
            ),
            "position": {"x": 1.0, "y": 2.0, "z": 3.0, "orientation": 0.5},
            "target": {"state": "unknown"},
            "visibility": {
                "complete": False,
                "total_guid_count": 3,
                "guids": [200, 300],
            },
        },
    }


def _start_server() -> tuple[ObservationServer, ObservationStore]:
    store = ObservationStore(max_future_skew_ms=10_000)
    server = ObservationServer(store, TOKEN, port=0, idle_timeout_s=1.0)
    server.start_background()
    return server, store


def _connect(server: ObservationServer) -> socket.socket:
    assert server.bound_port is not None
    client = socket.create_connection(("127.0.0.1", server.bound_port), timeout=1.0)
    client.sendall(_frame_payload(_hello()))
    assert _recv_frame(client)["type"] == "hello_ack"
    return client


def _send_current_state(client: socket.socket) -> dict[str, object]:
    client.sendall(_frame_payload(_health()))
    health_ack = _recv_frame(client)
    assert health_ack["type"] == "health_ack"
    current_ms = time.time_ns() // 1_000_000
    observation = _observation(observed_at=current_ms - 10)
    client.sendall(_frame_payload(observation))
    return observation


def _wait_for_status(store: ObservationStore, expected: str) -> None:
    deadline = time.monotonic() + 1.0
    while time.monotonic() < deadline:
        if store.status_for(PLAYER_GUID).state == expected:
            return
        time.sleep(0.01)
    assert store.status_for(PLAYER_GUID).state == expected


def test_authenticated_receiver_accepts_health_and_observation_with_ack() -> None:
    server, store = _start_server()
    try:
        client = _connect(server)
        try:
            observation = _send_current_state(client)
            ack = _recv_frame(client)
            assert ack == {
                "type": "ack",
                "sequence": observation["observation"]["sequence"],
                "state_revision": observation["observation"]["state_revision"],
                "world_generation": 3,
            }
            stored = store.latest_for(PLAYER_GUID)
            assert stored is not None
            assert stored.observation.target.state == "unknown"
            assert stored.observation.visibility.complete is False
            assert stored.observation.visibility.total_guid_count == 3
            assert stored.observation.visibility.guids == (200, 300)
        finally:
            client.close()
    finally:
        server.close()


def test_receiver_rejects_stale_sequence_and_does_not_keep_it() -> None:
    server, store = _start_server()
    try:
        client = _connect(server)
        try:
            _send_current_state(client)
            assert _recv_frame(client)["type"] == "ack"
            client.sendall(_frame_payload(_observation(sequence=0, observed_at=1_000)))
            error = _recv_frame(client)
            assert error["type"] == "error"
            assert error["code"] == "stale_sequence"
            _wait_for_status(store, "disconnected")
            assert server.health().rejected == 1
        finally:
            client.close()
    finally:
        server.close()


def test_receiver_disconnect_invalidates_the_latest_snapshot() -> None:
    server, store = _start_server()
    try:
        client = _connect(server)
        _send_current_state(client)
        assert _recv_frame(client)["type"] == "ack"
        assert store.latest_for(PLAYER_GUID) is not None
        client.close()
        _wait_for_status(store, "disconnected")
        assert store.latest_for(PLAYER_GUID) is None
        assert store.stats().last_invalidation_reason == "disconnect"
    finally:
        server.close()


def test_store_rejects_unchanged_state_with_a_new_source_timestamp() -> None:
    store = ObservationStore(max_future_skew_ms=10_000)
    first = _observation(observed_at=1_000)
    second = _observation(
        sequence=2,
        state_revision=1,
        observed_at=1_001,
        position_observed_at=1_000,
    )
    store.accept(Observation.from_mapping(first["observation"]), now_ms=1_000)
    with pytest.raises(ObservationRejected) as error:
        store.accept(Observation.from_mapping(second["observation"]), now_ms=1_001)
    assert error.value.code == "unchanged_state_refresh"
