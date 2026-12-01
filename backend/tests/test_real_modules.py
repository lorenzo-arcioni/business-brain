from fastapi.testclient import TestClient

from brain.main import DEFAULT_DIR, create_app

REAL = ["M02_crm", "M03_funnel", "M05_demand", "M08_capacity"]
DEPENDENTS = ["M03_funnel", "M05_demand", "M08_capacity", "M09_fiscal"]


def test_a1_real_modules_cascade(engine):
    client = TestClient(create_app(engine=engine, modules_dir=DEFAULT_DIR, package="brain.modules",
                                   start_scheduler=False))
    data = client.get("/api/modules").json()
    by_id = {m["id"]: m for m in data["modules"]}
    assert all(by_id[i]["enabled"] for i in REAL)
    assert {u["module_id"] for u in data["menu"]} >= set(REAL)

    preview = client.post("/api/modules/M02_crm/disable?dry_run=true").json()
    assert sorted(preview["impact"]) == sorted(DEPENDENTS)
    client.post("/api/modules/M02_crm/disable")
    data = client.get("/api/modules").json()
    by_id = {m["id"]: m for m in data["modules"]}
    assert not any(by_id[i]["enabled"] for i in REAL)
    assert "M02_crm" in by_id["M03_funnel"]["disabled_reason"]
    assert not {u["module_id"] for u in data["menu"]} & set(REAL)
    assert client.get("/api/M03_funnel/rates").status_code == 503
    assert client.post("/api/modules/M08_capacity/run").status_code == 503
