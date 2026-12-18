"""
Rate-limit en memoria por IP con ventana deslizante (v1.5.0).

Límites:
  - /api/v1/public/* .................. 20 req/min
  - /api/v1/repertoire/spotify/search . 60 req/min
  - /api/v1/lyrics/* .................. 60 req/min
  - /api/v1/chords/search ............. 60 req/min

Los límites son constantes de módulo para poder monkeypatchearlos en tests.
"""
from __future__ import annotations

import threading
import time
from collections import defaultdict, deque
from typing import Optional, Tuple

PUBLIC_LIMIT = 20
HEAVY_LIMIT = 60
WINDOW_SECONDS = 60

PUBLIC_PREFIXES = ("/api/v1/public/",)
HEAVY_PREFIXES = (
    "/api/v1/repertoire/spotify/search",
    "/api/v1/lyrics/",
    "/api/v1/chords/search",
)

RATE_LIMIT_DETAIL = "Demasiadas peticiones. Inténtalo en unos segundos."


class SlidingWindowLimiter:
    """Contador en memoria: por clave guarda los timestamps de la ventana actual."""

    def __init__(self) -> None:
        self._hits: dict = defaultdict(deque)
        self._lock = threading.Lock()

    def check(self, key, limit: int, window: float = WINDOW_SECONDS, now: Optional[float] = None) -> bool:
        """Devuelve True si la petición está permitida y la registra; False si excede el límite."""
        current = time.monotonic() if now is None else now
        with self._lock:
            hits = self._hits[key]
            cutoff = current - window
            while hits and hits[0] <= cutoff:
                hits.popleft()
            if len(hits) >= limit:
                return False
            hits.append(current)
            return True

    def reset(self) -> None:
        with self._lock:
            self._hits.clear()


limiter = SlidingWindowLimiter()


def limit_for_path(path: str) -> Tuple[Optional[int], Optional[str]]:
    """Devuelve (límite_por_minuto, bucket) para la ruta o (None, None) si no está limitada."""
    for prefix in PUBLIC_PREFIXES:
        if path.startswith(prefix):
            return PUBLIC_LIMIT, "public"
    for prefix in HEAVY_PREFIXES:
        if path == prefix or path.startswith(prefix):
            return HEAVY_LIMIT, "heavy"
    return None, None


def client_ip(request) -> str:
    """Primera IP de X-Forwarded-For o la IP directa del cliente."""
    xff = request.headers.get("x-forwarded-for")
    if xff:
        first = xff.split(",")[0].strip()
        if first:
            return first
    if request.client and request.client.host:
        return request.client.host
    return "unknown"


def check_request(request, now: Optional[float] = None) -> bool:
    """True si la petición puede pasar; False si debe responderse 429."""
    limit, bucket = limit_for_path(request.url.path)
    if limit is None:
        return True
    return limiter.check((bucket, client_ip(request)), limit, WINDOW_SECONDS, now=now)
