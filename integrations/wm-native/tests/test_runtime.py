from __future__ import annotations

import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).parents[1] / "src"))

from wm_native import (
    NativeObservationRuntime,
    NativeObservationStartupError,
)
from wm_native.constants import TOKEN_ENV

TOKEN = "runtime-test-token"
PLAYER_GUID = 12345


def test_no_token_disables_the_runtime(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv(TOKEN_ENV, raising=False)
    assert NativeObservationRuntime.start_from_env(port=0) is None


def test_runtime_starts_reports_live_health_and_closes_idempotently(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv(TOKEN_ENV, TOKEN)
    runtime = NativeObservationRuntime.start_from_env(
        port=0,
        allowed_player_guid=PLAYER_GUID,
    )
    assert runtime is not None
    try:
        assert runtime.is_running is True
        health = runtime.health()
        assert health.running is True
        assert health.receiver.thread_alive is True
        assert health.receiver.failed is False
        assert health.receiver.bound_port is not None
        assert health.store.active_player_guid is None
    finally:
        runtime.close()
        runtime.close()
    assert runtime.is_running is False
    assert runtime.store.stats().last_invalidation_reason == "runtime_shutdown"


def test_invalid_configuration_is_one_typed_startup_error(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv(TOKEN_ENV, TOKEN)
    with pytest.raises(NativeObservationStartupError) as error:
        NativeObservationRuntime.start_from_env(port=70_000)
    assert error.value.code == "native_observation_start_failed"
