"""Generación de códigos QR PNG con segno (v1.5.0)."""
from __future__ import annotations

import io

import segno


def make_qr_png(data: str, size: int = 360) -> bytes:
    """Devuelve un PNG de un QR para `data`, con un tamaño aproximado de `size` px."""
    qr = segno.make(data, error="m")
    border = 2
    try:
        modules = qr.symbol_size(scale=1, border=border)[0]
    except Exception:
        modules = 25
    scale = max(1, int(round(size / max(1, modules))))
    buf = io.BytesIO()
    qr.save(buf, kind="png", scale=scale, border=border)
    return buf.getvalue()
