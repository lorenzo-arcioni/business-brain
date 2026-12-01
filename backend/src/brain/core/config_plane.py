from __future__ import annotations

from datetime import datetime, timezone
from typing import Any, cast

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, ConfigDict, Field, ValidationError, model_validator
from sqlalchemy import Connection, Engine, func, insert, select, update, JSON

from brain.core.db import config_entries, config_history


class ConfigError(Exception):
    pass


class UnknownKeyError(ConfigError):
    pass


class ConfirmRequired(ConfigError):
    pass


def Param(
    default: Any,
    *,
    min: float | None = None,
    max: float | None = None,
    unit: str | None = None,
    label: str | None = None,
    group: str | None = None,
    help: str | None = None,
    sensitive: bool = False,
    dangerous: bool = False,
    widget: str | None = None,
) -> Any:
    """Campo di configurazione con metadati per la UI."""
    extra: dict[str, Any] = {
        k: v
        for k, v in dict(unit=unit, label=label, group=group, help=help, widget=widget).items()
        if v is not None
    }
    if sensitive:
        extra["sensitive"] = True
    if dangerous:
        extra["dangerous"] = True
    if isinstance(default, (list, tuple)):
        # i vincoli su liste si applicano agli elementi (vedi ModuleConfig._check)
        if min is not None:
            extra["item_min"] = min
        if max is not None:
            extra["item_max"] = max
        return Field(default=list(default), json_schema_extra=extra)
    return Field(default=default, ge=min, le=max, json_schema_extra=extra)


class ModuleConfig(BaseModel):
    model_config = ConfigDict(extra="forbid")

    @model_validator(mode="after")
    def _check(self) -> ModuleConfig:
        for name, f in type(self).model_fields.items():
            extra = cast(dict[str, Any], f.json_schema_extra or {})
            value = getattr(self, name)
            if isinstance(value, list):
                lo, hi = extra.get("item_min"), extra.get("item_max")
                for x in value:
                    if (lo is not None and x < lo) or (hi is not None and x > hi):
                        raise ValueError(f"{name}: valore {x} fuori dai limiti [{lo}, {hi}]")
        self.cross_validate()
        return self

    def cross_validate(self) -> None:
        """Vincoli incrociati: da ridefinire, solleva ValueError."""

    @classmethod
    def defaults(cls) -> dict[str, Any]:
        return cls().model_dump(mode="json")


def _fmt(e: ValidationError) -> str:
    return "; ".join(
        (".".join(map(str, err["loc"])) + ": " if err["loc"] else "") + err["msg"]
        for err in e.errors()
    )


def _now() -> datetime:
    return datetime.now(timezone.utc)


class ConfigPlane:
    def __init__(self, engine: Engine) -> None:
        self.engine = engine
        self._schemas: dict[str, type[ModuleConfig]] = {}

    # ---- schemi ----
    def register(self, module_id: str, schema: type[ModuleConfig]) -> None:
        self._schemas[module_id] = schema

    def json_schema(self) -> dict[str, Any]:
        return {
            "$schema": "https://json-schema.org/draft/2020-12/schema",
            "type": "object",
            "properties": {
                mid: {**cls.model_json_schema(), "title": mid}
                for mid, cls in sorted(self._schemas.items())
            },
        }

    def _split(self, key: str) -> tuple[str, str, type[ModuleConfig]]:
        mid, _, field = key.partition(".")
        schema = self._schemas.get(mid)
        if schema is None or field not in schema.model_fields:
            raise UnknownKeyError(key)
        return mid, field, schema

    # ---- lettura ----
    @staticmethod
    def _version(c: Connection) -> int:
        return int(c.execute(select(func.max(config_entries.c.version))).scalar() or 0)

    def config_version(self) -> int:
        with self.engine.connect() as c:
            return self._version(c)

    def _module_values(
        self, c: Connection, mid: str, schema: type[ModuleConfig]
    ) -> dict[str, Any]:
        values = schema.defaults()
        rows = c.execute(
            select(config_entries.c.key, config_entries.c.value).where(
                config_entries.c.key.startswith(mid + ".", autoescape=True)
            )
        )
        for key, value in rows:
            field = key.split(".", 1)[1]
            if field in values:
                values[field] = value
        return values

    def get_all(self) -> dict[str, Any]:
        out: dict[str, Any] = {}
        with self.engine.connect() as c:
            for mid, schema in sorted(self._schemas.items()):
                for field, value in self._module_values(c, mid, schema).items():
                    out[f"{mid}.{field}"] = value
        return out

    def get(self, key: str) -> Any:
        mid, field, schema = self._split(key)
        with self.engine.connect() as c:
            return self._module_values(c, mid, schema)[field]

    def snapshot(self, module_id: str) -> ModuleConfig:
        """Configurazione validata, letta una volta a inizio run."""
        schema = self._schemas[module_id]
        with self.engine.connect() as c:
            return schema.model_validate(self._module_values(c, module_id, schema))

    # ---- seed ----
    def seed(self) -> int:
        """Inserisce i default mancanti (primo avvio o nuovi parametri). Ritorna quanti."""
        with self.engine.begin() as c:
            existing = {r[0] for r in c.execute(select(config_entries.c.key))}
            version = max(self._version(c), 1)
            rows = [
                {
                    "key": f"{mid}.{f}",
                    "value": JSON.NULL if v is None else v,
                    "version": version,
                    "updated_at": _now(),
                }
                for mid, schema in self._schemas.items()
                for f, v in schema.defaults().items()
                if f"{mid}.{f}" not in existing
            ]
            if rows:
                c.execute(insert(config_entries), rows)
            return len(rows)

    # ---- scrittura ----
    def set(
        self, key: str, value: Any, *, reason: str | None = None, confirm: bool = False
    ) -> dict[str, Any]:
        mid, field, schema = self._split(key)
        extra = cast(dict[str, Any], schema.model_fields[field].json_schema_extra or {})
        if extra.get("dangerous") and not confirm:
            raise ConfirmRequired(key)
        with self.engine.begin() as c:
            current = self._module_values(c, mid, schema)
            try:
                candidate = schema.model_validate({**current, field: value})
            except ValidationError as e:
                raise ConfigError(_fmt(e)) from e
            new_value = candidate.model_dump(mode="json")[field]
            old_value = current[field]
            if new_value == old_value:
                return {"key": key, "value": new_value, "config_version": self._version(c),
                        "changed": False}
            version = self._version(c) + 1
            c.execute(
                update(config_entries)
                .where(config_entries.c.key == key)
                .values(value=JSON.NULL if new_value is None else new_value, version=version, updated_at=_now())
            )
            c.execute(
                insert(config_history).values(
                    key=key, old_value=old_value, new_value=new_value,
                    config_version=version, changed_at=_now(), reason=reason,
                )
            )
        return {"key": key, "value": new_value, "config_version": version, "changed": True}

    # ---- storico e ripristino ----
    def history(self, key: str | None = None, limit: int = 100) -> list[dict[str, Any]]:
        q = select(config_history).order_by(config_history.c.id.desc()).limit(limit)
        if key:
            q = q.where(config_history.c.key == key)
        with self.engine.connect() as c:
            return [
                {
                    "id": r.id, "key": r.key, "old_value": r.old_value, "new_value": r.new_value,
                    "config_version": r.config_version, "changed_at": r.changed_at.isoformat(),
                    "reason": r.reason,
                }
                for r in c.execute(q)
            ]

    def value_at(self, key: str, version: int) -> Any:
        _, field, schema = self._split(key)
        with self.engine.connect() as c:
            rows = list(
                c.execute(
                    select(config_history)
                    .where(config_history.c.key == key)
                    .order_by(config_history.c.id)
                )
            )
        past = [r for r in rows if r.config_version <= version]
        if past:
            return past[-1].new_value
        if rows:
            return rows[0].old_value
        return schema.defaults()[field]

    def rollback(
        self,
        key: str,
        *,
        to_version: int | None = None,
        to_default: bool = False,
        reason: str | None = None,
        confirm: bool = False,
    ) -> dict[str, Any]:
        _, field, schema = self._split(key)
        if to_default:
            target = schema.defaults()[field]
        elif to_version is not None:
            target = self.value_at(key, to_version)
        else:
            last = self.history(key, limit=1)
            if not last:
                raise ConfigError(f"Nessuna modifica da annullare per {key}")
            target = last[0]["old_value"]
        return self.set(key, target, reason=reason or "rollback", confirm=confirm)


# ---- API ----
class ConfigUpdate(BaseModel):
    value: Any
    reason: str | None = None
    confirm: bool = False


class RollbackBody(BaseModel):
    key: str
    to_version: int | None = None
    to_default: bool = False
    reason: str | None = None
    confirm: bool = False


router = APIRouter(prefix="/api/config", tags=["config"])


def _plane(request: Request) -> ConfigPlane:
    return cast(ConfigPlane, request.app.state.plane)


def _guard(fn: Any, *a: Any, **k: Any) -> Any:
    try:
        return fn(*a, **k)
    except UnknownKeyError as e:
        raise HTTPException(404, f"Chiave sconosciuta: {e.args[0]}") from e
    except ConfirmRequired as e:
        raise HTTPException(409, f"Parametro pericoloso: serve confirm=true ({e.args[0]})") from e
    except ConfigError as e:
        raise HTTPException(422, str(e)) from e


@router.get("/schema")
def get_schema(request: Request) -> dict[str, Any]:
    return _plane(request).json_schema()


@router.get("/history")
def get_history(request: Request, key: str | None = None, limit: int = 100) -> list[dict[str, Any]]:
    return _plane(request).history(key, limit)


@router.get("")
def get_config(request: Request) -> dict[str, Any]:
    p = _plane(request)
    return {"config_version": p.config_version(), "values": p.get_all()}


@router.put("/{key}")
def put_config(key: str, body: ConfigUpdate, request: Request) -> dict[str, Any]:
    return cast(
        dict[str, Any],
        _guard(_plane(request).set, key, body.value, reason=body.reason, confirm=body.confirm),
    )


@router.post("/rollback")
def post_rollback(body: RollbackBody, request: Request) -> dict[str, Any]:
    return cast(
        dict[str, Any],
        _guard(
            _plane(request).rollback, body.key, to_version=body.to_version,
            to_default=body.to_default, reason=body.reason, confirm=body.confirm,
        ),
    )