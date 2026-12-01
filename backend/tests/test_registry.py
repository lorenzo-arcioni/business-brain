import pytest
from fastapi.testclient import TestClient

from brain.core.registry import RegistryError


def test_a1_cycle_blocks_startup(mods, build):
    mods.add("M91_a", depends_on=["M92_b"]).add("M92_b", depends_on=["M91_a"])
    with pytest.raises(RegistryError, match="ciclo"):
        build()


def test_duplicate_provides_and_tables_blocked(mods, build):
    mods.add("M91_a", provides=["dp.x"], tables=["t1"])
    mods.add("M92_b", provides=["dp.x"], tables=["t1"])
    with pytest.raises(RegistryError) as e:
        build()
    assert "dp.x" in str(e.value) and "t1" in str(e.value)


def test_missing_dependency_disables_module(mods, build):
    mods.add("M91_a", depends_on=["M99_missing"]).add("M92_b")
    data = TestClient(build()).get("/api/modules").json()
    by_id = {m["id"]: m for m in data["modules"]}
    assert not by_id["M91_a"]["enabled"]
    assert "M99_missing" in by_id["M91_a"]["disabled_reason"]
    assert by_id["M92_b"]["enabled"]


def test_a1_disable_cascades_to_dependents_and_menu(mods, build):
    mods.add("M91_base", provides=["dp.base"])
    mods.add("M92_mid", depends_on=["M91_base"])
    mods.add("M93_leaf", consumes=["dp.base"])  # dipendenza implicita via dp.*
    mods.add("M94_free")
    client = TestClient(build())

    preview = client.post("/api/modules/M91_base/disable?dry_run=true").json()
    assert preview["applied"] is False
    assert preview["impact"] == ["M92_mid", "M93_leaf"]

    client.post("/api/modules/M91_base/disable")
    data = client.get("/api/modules").json()
    by_id = {m["id"]: m for m in data["modules"]}
    assert [by_id[i]["enabled"] for i in ("M91_base", "M92_mid", "M93_leaf", "M94_free")] == [
        False, False, False, True]
    assert "M91_base" in by_id["M92_mid"]["disabled_reason"]
    assert [m["module_id"] for m in data["menu"]] == ["M94_free"]

    client.post("/api/modules/M91_base/enable")
    data = client.get("/api/modules").json()
    assert all(m["enabled"] for m in data["modules"])
    assert len(data["menu"]) == 4


def test_flags_persist_across_restart(mods, build):
    mods.add("M91_base").add("M92_mid", depends_on=["M91_base"])
    TestClient(build()).post("/api/modules/M91_base/disable")
    data = TestClient(build()).get("/api/modules").json()
    assert not any(m["enabled"] for m in data["modules"])