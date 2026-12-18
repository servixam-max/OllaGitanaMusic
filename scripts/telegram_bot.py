#!/usr/bin/env python3
"""
Bot de Telegram (polling mínimo con httpx) para Olla Gitana Music.

Variables de entorno:
  TELEGRAM_BOT_TOKEN  token del bot (obligatorio para ejecutarlo)
  API_BASE            URL del backend (por defecto http://127.0.0.1:8005)
  API_TOKEN           si existe, se envía como cabecera X-API-Token

Comandos:
  /repertorio                       Lista los temas en repertorio
  /proponer <título> - <artista>    Propone una canción
  /votar <id> <1-5>                 Vota una canción (1 a 5 estrellas)
  /eventos                          Próximos conciertos
  /stats                            Estadísticas de la banda
  /ayuda                            Muestra esta ayuda

Ejecución:  TELEGRAM_BOT_TOKEN=... python scripts/telegram_bot.py
"""
from __future__ import annotations

import os
import sys
import time
from typing import Optional

import httpx

TELEGRAM_BOT_TOKEN = os.getenv("TELEGRAM_BOT_TOKEN", "")
API_BASE = os.getenv("API_BASE", "http://127.0.0.1:8005").rstrip("/")
API_TOKEN = os.getenv("API_TOKEN", "")
TELEGRAM_API = f"https://api.telegram.org/bot{TELEGRAM_BOT_TOKEN}"

HELP_TEXT = """Comandos disponibles:
/repertorio — temas en repertorio
/proponer <título> - <artista> — proponer una canción
/votar <id> <1-5> — votar una canción
/eventos — próximos conciertos
/stats — estadísticas de la banda
/ayuda — esta ayuda

Ejemplo: /proponer Entre dos aguas - Paco de Lucía"""


def _headers() -> dict:
    headers = {"Accept": "application/json"}
    if API_TOKEN:
        headers["X-API-Token"] = API_TOKEN
    return headers


def api_get(path: str, params: Optional[dict] = None):
    resp = httpx.get(f"{API_BASE}{path}", params=params, headers=_headers(), timeout=20.0)
    resp.raise_for_status()
    return resp.json()


def api_post(path: str, payload: dict):
    resp = httpx.post(f"{API_BASE}{path}", json=payload, headers=_headers(), timeout=20.0)
    resp.raise_for_status()
    return resp.json()


def send_message(chat_id: int, text: str):
    try:
        httpx.post(
            f"{TELEGRAM_API}/sendMessage",
            json={"chat_id": chat_id, "text": text[:4000], "disable_web_page_preview": True},
            timeout=20.0,
        )
    except Exception as exc:  # noqa: BLE001
        print(f"[telegram] error enviando mensaje: {exc}", file=sys.stderr)


def _sender_name(user: dict) -> str:
    name = " ".join(p for p in [user.get("first_name"), user.get("last_name")] if p).strip()
    if not name:
        name = user.get("username") or f"Telegram {user.get('id', '')}".strip()
    return name


def _format_dt(raw: Optional[str]) -> str:
    raw = (raw or "").strip()
    if not raw:
        return "fecha por confirmar"
    try:
        dt = __import__("datetime").datetime.fromisoformat(raw.replace("Z", "+00:00"))
        return dt.strftime("%d/%m/%Y %H:%M")
    except Exception:
        return raw


def cmd_repertorio() -> str:
    songs = api_get("/api/v1/repertoire/songs", params={"status": "en_repertorio"})
    if not songs:
        return "El repertorio está vacío todavía."
    lines = ["🎸 Repertorio de Olla Gitana:"]
    for s in songs[:30]:
        rating = s.get("average_rating") or 0
        lines.append(f"• [{s['id']}] {s['title']} — {s['artist']} (★ {rating:.1f}, 👍 {s.get('yes_votes', 0)} / 👎 {s.get('no_votes', 0)})")
    if len(songs) > 30:
        lines.append(f"... y {len(songs) - 30} más")
    return "\n".join(lines)


def cmd_proponer(args: str, user: dict) -> str:
    text = args.strip()
    if " - " in text:
        title, artist = text.split(" - ", 1)
    elif "-" in text:
        title, artist = text.split("-", 1)
    else:
        return "Uso: /proponer <título> - <artista>\nEjemplo: /proponer Entre dos aguas - Paco de Lucía"
    title, artist = title.strip(), artist.strip()
    if not title or not artist:
        return "Uso: /proponer <título> - <artista>"
    song = api_post("/api/v1/repertoire/songs", {
        "title": title,
        "artist": artist,
        "proposed_by": _sender_name(user),
    })
    return f"✅ Propuesta creada: [{song['id']}] {song['title']} — {song['artist']}"


def cmd_votar(args: str, user: dict) -> str:
    parts = args.strip().split()
    if len(parts) < 2:
        return "Uso: /votar <id> <1-5>\nEjemplo: /votar 12 5"
    try:
        song_id = int(parts[0])
        rating = int(parts[1])
    except ValueError:
        return "El id y la votación deben ser números. Uso: /votar <id> <1-5>"
    if not 1 <= rating <= 5:
        return "La votación debe estar entre 1 y 5."
    song = api_post(f"/api/v1/repertoire/songs/{song_id}/vote", {
        "user_name": _sender_name(user),
        "rating": rating,
    })
    return (
        f"🗳️ Voto guardado para {song['title']} — {song['artist']}\n"
        f"Media: ★ {song.get('average_rating', 0):.2f} · votos: {song.get('total_votes', 0)}"
    )


def cmd_eventos() -> str:
    events = api_get("/api/v1/events")
    if not events:
        return "No hay eventos programados."
    lines = ["📅 Eventos:"]
    for e in events[:10]:
        loc = f" · {e['location']}" if e.get("location") else ""
        lines.append(f"• {_format_dt(e.get('event_date'))} — {e['name']}{loc}")
    return "\n".join(lines)


def cmd_stats() -> str:
    data = api_get("/api/v1/stats")
    songs = data.get("songs", {})
    votes = data.get("votes", {})
    events = data.get("events", {})
    return (
        "📊 Estadísticas de Olla Gitana\n"
        f"🎵 Canciones: {songs.get('total', 0)} · en repertorio: {songs.get('by_status', {}).get('en_repertorio', 0)}\n"
        f"⭐ Media: {songs.get('avg_rating', 0):.2f} · 🗳️ Votos: {votes.get('total', 0)}\n"
        f"👥 Miembros: {data.get('members', {}).get('total', 0)}\n"
        f"📅 Eventos: {events.get('total', 0)} (próximos: {events.get('upcoming', 0)})"
    )


def handle_command(text: str, user: dict) -> str:
    stripped = text.strip()
    if not stripped.startswith("/"):
        return "No entiendo ese mensaje. Escribe /ayuda para ver los comandos."
    head, _, args = stripped.partition(" ")
    command = head.split("@", 1)[0].lower()
    try:
        if command == "/repertorio":
            return cmd_repertorio()
        if command == "/proponer":
            return cmd_proponer(args, user)
        if command == "/votar":
            return cmd_votar(args, user)
        if command == "/eventos":
            return cmd_eventos()
        if command == "/stats":
            return cmd_stats()
        if command in ("/ayuda", "/help", "/start"):
            return HELP_TEXT
        return "Comando desconocido. Escribe /ayuda para ver los comandos."
    except httpx.HTTPStatusError as exc:
        detail = ""
        try:
            detail = exc.response.json().get("detail", "")
        except Exception:
            detail = exc.response.text[:200]
        return f"❌ Error del servidor ({exc.response.status_code}): {detail}"
    except Exception as exc:  # noqa: BLE001
        return f"❌ Error: {exc}"


def poll_forever():
    if not TELEGRAM_BOT_TOKEN:
        print("ERROR: falta la variable de entorno TELEGRAM_BOT_TOKEN", file=sys.stderr)
        sys.exit(1)
    offset = 0
    print(f"[telegram] bot iniciado · API_BASE={API_BASE}")
    while True:
        try:
            resp = httpx.get(
                f"{TELEGRAM_API}/getUpdates",
                params={"offset": offset, "timeout": 25},
                timeout=40.0,
            )
            resp.raise_for_status()
            updates = resp.json().get("result", [])
            for update in updates:
                offset = update.get("update_id", offset) + 1
                message = update.get("message") or update.get("edited_message")
                if not message:
                    continue
                chat_id = message.get("chat", {}).get("id")
                text = message.get("text") or ""
                user = message.get("from") or {}
                if chat_id is None or not text:
                    continue
                reply = handle_command(text, user)
                send_message(chat_id, reply)
        except KeyboardInterrupt:
            print("[telegram] detenido por el usuario")
            break
        except Exception as exc:  # noqa: BLE001
            print(f"[telegram] error en polling: {exc}", file=sys.stderr)
            time.sleep(3)


if __name__ == "__main__":
    poll_forever()
