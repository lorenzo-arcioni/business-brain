import pytest
from fastapi.testclient import TestClient

CFG = '''
from brain.core.config_plane import ModuleConfig, Param

class CapConfig(ModuleConfig):
    h_soft: list[float] = Param([6, 6, 6, 6, 6, 4, 0], min=0, max=14, unit="h",
        label="Ore consigliate", group="Vincoli", widget="weekdays")
    h_max: list[float] = Param([8, 8, 8, 8, 8, 6, 0], min=0, max=14, unit="h",
        label="Ore massime", group="Vincoli", widget="weekdays")
    prep_ratio: float = Param(0.5, min=0, max=3, label="Preparazione")
    wipe: bool = Param(False, dangerous=True, label="Cancella dati")

    def cross_validate(self):
        if any(s > m for s, m in zip(self.h_soft, self.h_max)):
            raise ValueError("h_soft deve essere <= h_max")
'''
KEY = "M95_cap.h_soft"
ORIG = [6.0, 6.0, 6.0, 6.0, 6.0, 4.0, 0.0]
NEW = [5.0, 5.0, 5.0, 5.0, 5.0, 3.0, 0.0]


@pytest.fixture
def client(mods, build):
    mods.add("M95_cap", config=CFG)
    return TestClient(build())


def test_schema_and_seed(client):
    schema = client.get("/api/config/schema").json()
    prop = schema["properties"]["M95_cap"]["properties"]["h_soft"]
    assert prop["label"] == "Ore consigliate" and prop["widget"] == "weekdays"
    cfg = client.get("/api/config").json()
    assert cfg["values"][KEY] == ORIG
    assert cfg["config_version"] == 1


def test_a2_change_history_rollback(client):
    r = client.put(f"/api/config/{KEY}", json={"value": NEW, "reason": "test"})
    assert r.status_code == 200 and r.json()["config_version"] == 2
    cfg = client.get("/api/config").json()
    assert cfg["values"][KEY] == NEW and cfg["config_version"] == 2

    hist = client.get("/api/config/history", params={"key": KEY}).json()
    assert len(hist) == 1
    assert hist[0]["old_value"] == ORIG and hist[0]["new_value"] == NEW
    assert hist[0]["reason"] == "test"

    r = client.post("/api/config/rollback", json={"key": KEY})
    assert r.status_code == 200
    assert client.get("/api/config").json()["values"][KEY] == ORIG
    assert len(client.get("/api/config/history", params={"key": KEY}).json()) == 2


def test_rollback_to_default_and_to_version(client):
    client.put(f"/api/config/{KEY}", json={"value": NEW})
    client.put(f"/api/config/{KEY}", json={"value": [4, 4, 4, 4, 4, 2, 0]})
    client.post("/api/config/rollback", json={"key": KEY, "to_version": 2})
    assert client.get("/api/config").json()["values"][KEY] == NEW
    client.post("/api/config/rollback", json={"key": KEY, "to_default": True})
    assert client.get("/api/config").json()["values"][KEY] == ORIG


def test_validation_errors(client):
    # vincolo incrociato
    r = client.put(f"/api/config/{KEY}", json={"value": [9, 9, 9, 9, 9, 9, 9]})
    assert r.status_code == 422
    # fuori dai limiti (elemento di lista)
    assert client.put(f"/api/config/{KEY}", json={"value": [-1] * 7}).status_code == 422
    # fuori dai limiti (scalare)
    assert client.put("/api/config/M95_cap.prep_ratio", json={"value": 9}).status_code == 422
    # chiave sconosciuta
    assert client.put("/api/config/M95_cap.nope", json={"value": 1}).status_code == 404
    # nessuna modifica registrata dopo errori
    assert client.get("/api/config/history").json() == []
    assert client.get("/api/config").json()["values"][KEY] == ORIG


def test_dangerous_needs_confirm(client):
    key = "M95_cap.wipe"
    assert client.put(f"/api/config/{key}", json={"value": True}).status_code == 409
    ok = client.put(f"/api/config/{key}", json={"value": True, "confirm": True})
    assert ok.status_code == 200


def test_rollback_without_history_is_422(client):
    assert client.post("/api/config/rollback", json={"key": KEY}).status_code == 422