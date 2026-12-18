"""Utilidades para el prefijo público (X-Forwarded-Prefix del proxy inverso)."""
from __future__ import annotations


def get_forwarded_prefix(request) -> str:
    """Devuelve el prefijo normalizado ('/olla') o '' si no hay cabecera."""
    raw = request.headers.get("x-forwarded-prefix", "") or ""
    raw = raw.split(",")[0].strip()
    if not raw or raw == "/":
        return ""
    if not raw.startswith("/"):
        raw = "/" + raw
    return raw.rstrip("/")
