from __future__ import annotations

from cryptography.fernet import Fernet, InvalidToken


class CryptoError(Exception):
    pass


def make_fernet(key: str) -> Fernet:
    if not key:
        raise CryptoError("FERNET_KEY non configurata")
    try:
        return Fernet(key.encode())
    except ValueError as e:
        raise CryptoError("FERNET_KEY non valida") from e


def encrypt(f: Fernet, value: str | None) -> bytes | None:
    if value is None or value == "":
        return None
    return f.encrypt(value.encode())


def decrypt(f: Fernet, token: bytes | None) -> str | None:
    if token is None:
        return None
    try:
        return f.decrypt(bytes(token)).decode()
    except InvalidToken as e:
        raise CryptoError("Dato non decifrabile con la chiave attuale") from e
