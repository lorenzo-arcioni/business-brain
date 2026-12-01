from fastapi.testclient import TestClient

from brain.main import DEFAULT_DIR, create_app

REAL = ["M02_crm", "M03_funnel", "M05_demand", "M08_capacity", "M09_fiscal", "M11_journal", "M12_recommender"]


def _client(engine) -> TestClient:
    return TestClient(create_app(engine=engine, modules_dir=DEFAULT_DIR, package="brain.modules",
                                 start_scheduler=False))


def _state(client: TestClient) -> tuple[dict, set]:
    data = client.get("/api/modules").json()
    return {m["id"]: m for m in data["modules"]}, {u["module_id"] for u in data["menu"]}


def test_a1_all_real_modules_load(engine):
    by_id, menu = _state(_client(engine))
    assert all(by_id[i]["enabled"] for i in REAL) and set(REAL) <= menu


def test_a1_disable_m02_cascades_to_m09(engine):
    c = _client(engine)
    impact = c.post("/api/modules/M02_crm/disable?dry_run=true").json()["impact"]
    assert "M09_fiscal" in impact and "M12_recommender" not in impact
    c.post("/api/modules/M02_crm/disable")
    by_id, menu = _state(c)
    assert not by_id["M09_fiscal"]["enabled"] and "M09_fiscal" not in menu
    assert by_id["M11_journal"]["enabled"] and by_id["M12_recommender"]["enabled"]
    assert c.get("/api/M09_fiscal/projection").status_code == 503


def test_a1_disable_m11_cascades_to_m12(engine):
    c = _client(engine)
    assert c.post("/api/modules/M11_journal/disable?dry_run=true").json()["impact"] == ["M12_recommender"]
    c.post("/api/modules/M11_journal/disable")
    by_id, menu = _state(c)
    assert not by_id["M11_journal"]["enabled"] and not by_id["M12_recommender"]["enabled"]
    assert not {"M11_journal", "M12_recommender"} & menu
    assert "M11_journal" in by_id["M12_recommender"]["disabled_reason"]
    assert by_id["M02_crm"]["enabled"] and by_id["M09_fiscal"]["enabled"]
