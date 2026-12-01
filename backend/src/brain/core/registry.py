from __future__ import annotations

import importlib
import importlib.util
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Literal, cast
from collections.abc import Callable

import yaml
from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, ConfigDict, Field, ValidationError
from sqlalchemy import Engine, insert, select, update

from brain.core.config_plane import ModuleConfig
from brain.core.db import module_state


class RegistryError(Exception):
    pass


class UiEntry(BaseModel):
    route: str
    label: str
    order: int = 100


class Manifest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    id: str = Field(pattern=r"^M\d{2}_[a-z0-9_]+$")
    name: str
    version: str = Field(pattern=r"^\d+\.\d+\.\d+$")
    layer: Literal["ingest", "model", "decision", "ui"]
    depends_on: list[str] = []
    optional_deps: list[str] = []
    consumes: list[str] = []
    provides: list[str] = []
    tables_owned: list[str] = []
    schedule: str
    feature_flag: str
    degraded_mode: str | None = None
    recommenders: list[str] = []
    config_schema: str | None = None
    ui: UiEntry | None = None


@dataclass
class ModuleInfo:
    manifest: Manifest
    path: Path

    @property
    def dirname(self) -> str:
        return self.path.name


@dataclass
class ModuleStatus:
    enabled: bool  # stato effettivo (dopo cascata)
    flag: bool  # interruttore scelto dall'utente
    reason: str | None


class Registry:
    def __init__(self, modules_dir: Path, package: str | None = None) -> None:
        self.modules_dir = Path(modules_dir)
        self.package = package
        self.modules: dict[str, ModuleInfo] = {}
        self.order: list[str] = []
        self.status: dict[str, ModuleStatus] = {}
        self.flags: dict[str, bool] = {}
        self._deps: dict[str, set[str]] = {}
        self._missing: dict[str, str] = {}
        self._schemas: dict[str, type[ModuleConfig]] = {}

    # ---- caricamento e controlli (5.3) ----
    def load(self) -> None:
        errors = self._scan()
        errors += self._check()
        if errors:
            raise RegistryError("Registry non valido:\n- " + "\n- ".join(errors))
        self.apply_flags({})

    def _scan(self) -> list[str]:
        errors: list[str] = []
        for f in sorted(self.modules_dir.glob("*/module.yaml")):
            try:
                m = Manifest.model_validate(yaml.safe_load(f.read_text("utf-8")) or {})
            except (ValidationError, yaml.YAMLError) as e:
                errors.append(f"{f}: manifest non valido: {e}")
                continue
            if m.id.lower() != f.parent.name.lower():
                errors.append(f"{f}: l'id '{m.id}' non coincide con la cartella '{f.parent.name}'")
            if m.id in self.modules:
                errors.append(f"modulo duplicato: {m.id}")
                continue
            self.modules[m.id] = ModuleInfo(m, f.parent)
        return errors

    def _check(self) -> list[str]:
        errors: list[str] = []
        providers: dict[str, list[str]] = {}
        owners: dict[str, list[str]] = {}
        for mid, info in self.modules.items():
            for dp in info.manifest.provides:
                providers.setdefault(dp, []).append(mid)
            for t in info.manifest.tables_owned:
                owners.setdefault(t, []).append(mid)
        for dp, ids in providers.items():
            if len(ids) > 1:
                errors.append(f"prodotto-dati '{dp}' fornito da più moduli: {', '.join(sorted(ids))}")
        for t, ids in owners.items():
            if len(ids) > 1:
                errors.append(f"tabella '{t}' dichiarata da più moduli: {', '.join(sorted(ids))}")

        self._deps, self._missing = {}, {}
        for mid, info in self.modules.items():
            deps: set[str] = set()
            for dep in info.manifest.depends_on:
                if dep in self.modules:
                    deps.add(dep)
                else:
                    self._missing.setdefault(mid, f"dipendenza mancante: {dep}")
            for dp in info.manifest.consumes:
                prov = providers.get(dp)
                if not prov:
                    self._missing.setdefault(mid, f"prodotto-dati mancante: {dp}")
                elif prov[0] != mid:
                    deps.add(prov[0])
            self._deps[mid] = deps

        rest = {m: set(d) for m, d in self._deps.items()}
        order: list[str] = []
        while True:
            ready = sorted(m for m, d in rest.items() if not d)
            if not ready:
                break
            for m in ready:
                order.append(m)
                del rest[m]
            for d in rest.values():
                d.difference_update(ready)
        if rest:
            errors.append("ciclo nelle dipendenze: " + self._find_cycle(rest))
        self.order = order
        return errors

    @staticmethod
    def _find_cycle(rest: dict[str, set[str]]) -> str:
        path = [sorted(rest)[0]]
        while True:
            nxt = sorted(rest[path[-1]])[0]
            if nxt in path:
                return " -> ".join(path[path.index(nxt):] + [nxt])
            path.append(nxt)

    # ---- flag e cascata ----
    def apply_flags(self, flags: dict[str, bool]) -> None:
        self.flags = dict(flags)
        status: dict[str, ModuleStatus] = {}
        for mid in self.order:
            flag = self.flags.get(mid, True)
            reason: str | None = None
            if not flag:
                reason = "disattivato dall'utente"
            elif mid in self._missing:
                reason = self._missing[mid]
            else:
                for dep in sorted(self._deps[mid]):
                    if not status[dep].enabled:
                        reason = f"dipendenza disattivata: {dep}"
                        break
            status[mid] = ModuleStatus(enabled=reason is None, flag=flag, reason=reason)
        self.status = status

    def dependents(self, module_id: str) -> list[str]:
        out: set[str] = set()
        stack = [module_id]
        while stack:
            cur = stack.pop()
            for m, deps in self._deps.items():
                if cur in deps and m not in out:
                    out.add(m)
                    stack.append(m)
        return sorted(out)

    def impact(self, module_id: str) -> list[str]:
        """Moduli oggi attivi che si spegnerebbero a cascata."""
        return [m for m in self.dependents(module_id) if self.status[m].enabled]

    def set_enabled(self, module_id: str, enabled: bool, engine: Engine | None = None) -> None:
        if module_id not in self.modules:
            raise KeyError(module_id)
        self.apply_flags({**self.flags, module_id: enabled})
        if engine is not None:
            self.save_state(engine)

    # ---- persistenza (module_state) ----
    def save_state(self, engine: Engine) -> None:
        with engine.begin() as c:
            existing = {r[0] for r in c.execute(select(module_state.c.module_id))}
            for mid, st in self.status.items():
                vals = {"enabled": st.flag, "disabled_reason": st.reason}
                if mid in existing:
                    c.execute(
                        update(module_state).where(module_state.c.module_id == mid).values(**vals)
                    )
                else:
                    c.execute(insert(module_state).values(module_id=mid, **vals))

    # ---- import dinamico ----
    def config_schemas(self) -> dict[str, type[ModuleConfig]]:
        for mid, info in self.modules.items():
            rel = info.manifest.config_schema
            if not rel or mid in self._schemas:
                continue
            name = f"brain_cfg_{mid}"
            spec = importlib.util.spec_from_file_location(name, info.path / rel)
            if spec is None or spec.loader is None:
                raise RegistryError(f"{mid}: config_schema non caricabile: {rel}")
            mod = importlib.util.module_from_spec(spec)
            sys.modules[name] = mod
            spec.loader.exec_module(mod)
            found = [
                o for o in vars(mod).values()
                if isinstance(o, type) and issubclass(o, ModuleConfig)
                and o is not ModuleConfig and o.__module__ == name
            ]
            if len(found) != 1:
                raise RegistryError(f"{mid}: {rel} deve definire una sola sottoclasse di ModuleConfig")
            self._schemas[mid] = found[0]
        return dict(self._schemas)

    def _import(self, module_id: str, sub: str) -> Any | None:
        if not self.package:
            return None
        name = f"{self.package}.{self.modules[module_id].dirname}.{sub}"
        if importlib.util.find_spec(name) is None:
            return None
        return importlib.import_module(name)

    def import_router(self, module_id: str) -> APIRouter | None:
        mod = self._import(module_id, "router")
        return cast(APIRouter, mod.router) if mod is not None else None

    def import_module_class(self, module_id: str) -> type | None:
        mod = self._import(module_id, "module")
        return cast(type, mod.Module) if mod is not None else None

    def import_recommenders(self, module_id: str) -> Callable[[Any], list[Any]] | None:
        """Funzione uniforme `recommend(ctx)` del modulo; None se non dichiara recommender."""
        if not self.modules[module_id].manifest.recommenders:
            return None
        cls = self.import_module_class(module_id)
        if cls is None or not hasattr(cls, "recommend"):
            return None
        return cast(Callable[[Any], list[Any]], cls().recommend)


def load_flags(engine: Engine) -> dict[str, bool]:
    with engine.connect() as c:
        return {r.module_id: r.enabled for r in c.execute(select(module_state))}


# ---- API ----
router = APIRouter(prefix="/api/modules", tags=["modules"])


def _reg(request: Request) -> Registry:
    return cast(Registry, request.app.state.registry)


@router.get("")
def list_modules(request: Request) -> dict[str, Any]:
    reg: Registry = _reg(request)
    with request.app.state.engine.connect() as c:
        rows = {r.module_id: r for r in c.execute(select(module_state))}
    mods: list[dict[str, Any]] = []
    for mid in sorted(reg.modules):
        m, st, row = reg.modules[mid].manifest, reg.status[mid], rows.get(mid)
        mods.append({
            "id": mid, "name": m.name, "version": m.version, "layer": m.layer,
            "enabled": st.enabled, "flag": st.flag, "disabled_reason": st.reason,
            "depends_on": m.depends_on, "optional_deps": m.optional_deps,
            "schedule": m.schedule, "ui": m.ui.model_dump() if m.ui else None,
            "health": row.health if row else "ok",
            "last_run_at": row.last_run_at.isoformat() if row and row.last_run_at else None,
        })
    menu = sorted(
        (x["ui"] | {"module_id": x["id"]} for x in mods if x["enabled"] and x["ui"]),
        key=lambda u: u["order"],
    )
    return {"modules": mods, "menu": menu}


def _toggle(module_id: str, request: Request, enabled: bool, dry_run: bool) -> dict[str, Any]:
    reg = _reg(request)
    if module_id not in reg.modules:
        raise HTTPException(404, f"Modulo sconosciuto: {module_id}")
    impact = reg.impact(module_id) if not enabled else []
    if dry_run:
        return {"module_id": module_id, "applied": False, "impact": impact}
    reg.set_enabled(module_id, enabled, engine=request.app.state.engine)
    st = reg.status[module_id]
    return {"module_id": module_id, "applied": True, "impact": impact,
            "enabled": st.enabled, "disabled_reason": st.reason}


@router.post("/{module_id}/disable")
def disable_module(module_id: str, request: Request, dry_run: bool = False) -> dict[str, Any]:
    return _toggle(module_id, request, False, dry_run)


@router.post("/{module_id}/enable")
def enable_module(module_id: str, request: Request, dry_run: bool = False) -> dict[str, Any]:
    return _toggle(module_id, request, True, dry_run)