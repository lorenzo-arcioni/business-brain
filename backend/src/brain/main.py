from __future__ import annotations

from collections.abc import AsyncIterator, Callable
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import Depends, FastAPI, HTTPException, Request
from brain.core.static import SPAStaticFiles 
from sqlalchemy import Engine

import brain.modules
from brain.core import config_plane, registry as registry_mod, runs
from brain.core.config_plane import ConfigPlane
from brain.core.db import get_settings, make_engine
from brain.core.registry import Registry, load_flags
from brain.core.scheduler import Scheduler, make_runner

DEFAULT_DIR = Path(brain.modules.__file__).parent


def _require_enabled(module_id: str) -> Callable[[Request], None]:
    def dep(request: Request) -> None:
        st = request.app.state.registry.status.get(module_id)
        if st is None or not st.enabled:
            raise HTTPException(503, f"Modulo {module_id} disattivato")

    return dep


def create_app(
    *,
    engine: Engine | None = None,
    modules_dir: Path | None = None,
    package: str | None = "brain.modules",
    start_scheduler: bool = True,
) -> FastAPI:
    settings = get_settings()
    engine = engine or make_engine(settings.database_url)

    registry = Registry(modules_dir or DEFAULT_DIR, package=package)
    registry.load()  # solleva RegistryError (cicli, duplicati, conflitti): l'avvio si interrompe

    plane = ConfigPlane(engine)
    for mid, schema in registry.config_schemas().items():
        plane.register(mid, schema)
    plane.seed()

    registry.apply_flags(load_flags(engine))
    registry.save_state(engine)

    scheduler = Scheduler(settings.tz)

    @asynccontextmanager
    async def lifespan(_: FastAPI) -> AsyncIterator[None]:
        if start_scheduler:
            scheduler.sync(registry, make_runner(engine, registry, plane))
            scheduler.start()
        yield
        scheduler.shutdown()

    app = FastAPI(title="Business Brain", lifespan=lifespan)
    app.state.engine = engine
    app.state.registry = registry
    app.state.plane = plane
    app.state.scheduler = scheduler

    app.include_router(config_plane.router)
    app.include_router(registry_mod.router)
    app.include_router(runs.router)

    for mid in registry.order:
        mod_router = registry.import_router(mid)
        if mod_router is not None:
            app.include_router(
                mod_router, prefix=f"/api/{mid}", dependencies=[Depends(_require_enabled(mid))]
            )

    static = Path(settings.static_dir)
    if static.is_dir():
        app.mount("/", SPAStaticFiles(directory=static, html=True), name="ui")
    return app