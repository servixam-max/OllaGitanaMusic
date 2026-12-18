"""Páginas HTML públicas autocontenidas (v1.5.0): bolo, EPK, contratación y merch."""
from __future__ import annotations

import html
import json
import re
from datetime import date, datetime, timezone
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from fastapi.responses import HTMLResponse, Response
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.v1.members import DEFAULT_MEMBERS
from app.core.config import settings
from app.core.database import get_db
from app.core.prefix import get_forwarded_prefix
from app.core.qr import make_qr_png
from app.models.event import BandEvent
from app.models.member import BandMember
from app.models.repertoire import SongProposal

router = APIRouter(prefix="/public", tags=["Public Pages"])

WEEKDAYS_ES = ["lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"]
MONTHS_ES = [
    "enero", "febrero", "marzo", "abril", "mayo", "junio",
    "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre",
]


def esc(value) -> str:
    return html.escape(str(value if value is not None else ""), quote=True)


def format_date_es(raw: Optional[str]) -> str:
    raw = (raw or "").strip()
    if not raw:
        return "Fecha por confirmar"
    try:
        dt = datetime.fromisoformat(raw.replace("Z", "+00:00"))
    except Exception:
        return raw
    base = f"{WEEKDAYS_ES[dt.weekday()]}, {dt.day} de {MONTHS_ES[dt.month - 1]} de {dt.year}"
    has_time = "T" in raw or (" " in raw and ":" in raw)
    if has_time:
        base += f" · {dt.hour:02d}:{dt.minute:02d}"
    return base


def _parse_dt(raw: Optional[str]) -> Optional[datetime]:
    raw = (raw or "").strip()
    if not raw:
        return None
    try:
        dt = datetime.fromisoformat(raw.replace("Z", "+00:00"))
        if dt.tzinfo is not None:
            dt = dt.astimezone(timezone.utc).replace(tzinfo=None)
        return dt
    except Exception:
        return None


def _parse_setlist(event: BandEvent) -> list:
    try:
        data = json.loads(event.setlist_json) if event.setlist_json else []
        return data if isinstance(data, list) else []
    except Exception:
        return []


async def _upcoming_events(db: AsyncSession) -> List[BandEvent]:
    result = await db.execute(select(BandEvent))
    events = list(result.scalars().all())
    today = date.today()
    upcoming = []
    for ev in events:
        dt = _parse_dt(ev.event_date)
        if dt is None:
            continue
        if dt.date() >= today:
            upcoming.append((dt, ev))
    upcoming.sort(key=lambda pair: pair[0])
    return [ev for _, ev in upcoming]


BASE_CSS = """
:root{--bg:#121214;--card:#1b1b20;--gold:#E5A93C;--gold-soft:rgba(229,169,60,.14);--text:#f3f3f5;--muted:#a0a0a5;--border:#2b2b33}
*{box-sizing:border-box}
html,body{margin:0;padding:0}
body{background:var(--bg);color:var(--text);font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,"Helvetica Neue",Arial,sans-serif;line-height:1.55;-webkit-font-smoothing:antialiased}
a{color:var(--gold);text-decoration:none}
a:hover{text-decoration:underline}
img{max-width:100%;display:block}
.wrap{max-width:720px;margin:0 auto;padding:22px 18px 56px}
.brand{display:inline-flex;align-items:center;gap:10px;font-weight:800;letter-spacing:.08em;text-transform:uppercase;color:var(--gold);font-size:14px;margin-bottom:22px}
.brand .dot{width:10px;height:10px;border-radius:50%;background:var(--gold);box-shadow:0 0 14px rgba(229,169,60,.8)}
h1{font-size:30px;line-height:1.15;margin:0 0 10px;letter-spacing:-.01em}
h2{font-size:19px;margin:34px 0 12px;color:var(--gold);letter-spacing:.02em}
p{margin:0 0 12px}
.meta{color:var(--muted);font-size:15px;margin-bottom:4px}
.notes{white-space:pre-line;background:var(--card);border:1px solid var(--border);border-radius:14px;padding:14px 16px;margin:16px 0}
.card{background:var(--card);border:1px solid var(--border);border-radius:14px;padding:14px 16px;margin-bottom:12px}
.actions{display:flex;flex-wrap:wrap;gap:10px;margin:18px 0}
.btn{display:inline-flex;align-items:center;justify-content:center;gap:8px;min-height:46px;padding:10px 18px;border-radius:12px;border:1px solid var(--gold);background:var(--gold);color:#121214;font-weight:700;font-size:15px;cursor:pointer;text-align:center}
.btn:hover{text-decoration:none;filter:brightness(1.06)}
.btn-ghost{background:transparent;color:var(--gold)}
ul.clean{list-style:none;margin:0;padding:0}
ul.clean li{padding:10px 0;border-bottom:1px solid var(--border)}
ul.clean li:last-child{border-bottom:none}
.song{display:flex;gap:12px;align-items:center}
.song .cover{width:56px;height:56px;border-radius:10px;object-fit:cover;background:#26262d;flex:0 0 auto}
.song .info{min-width:0;flex:1}
.song .title{font-weight:700}
.song .artist{color:var(--muted);font-size:14px}
audio{width:100%;margin-top:8px;accent-color:var(--gold)}
label{display:block;font-size:14px;color:var(--muted);margin:12px 0 5px}
input,textarea{width:100%;background:#151519;color:var(--text);border:1px solid var(--border);border-radius:10px;padding:11px 12px;font-size:16px;font-family:inherit}
input:focus,textarea:focus{outline:none;border-color:var(--gold)}
textarea{min-height:110px;resize:vertical}
.hp{position:absolute!important;left:-9999px!important;width:1px!important;height:1px!important;overflow:hidden!important;opacity:0!important}
.msg{margin-top:14px;padding:12px 14px;border-radius:10px;font-size:15px;display:none}
.msg.ok{display:block;background:var(--gold-soft);border:1px solid var(--gold);color:var(--gold)}
.msg.err{display:block;background:rgba(255,80,80,.12);border:1px solid #ff5050;color:#ff9a9a}
.footer{margin-top:42px;padding-top:18px;border-top:1px solid var(--border);display:flex;flex-wrap:wrap;gap:16px;font-size:14px;color:var(--muted)}
.tag{display:inline-block;font-size:12px;letter-spacing:.06em;text-transform:uppercase;color:var(--gold);border:1px solid var(--gold);border-radius:999px;padding:2px 10px;margin-bottom:10px}
.muted{color:var(--muted)}
"""


def _layout(title: str, prefix: str, body: str) -> HTMLResponse:
    page = f"""<!DOCTYPE html>
<html lang="es">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="theme-color" content="#121214">
<title>{esc(title)}</title>
<style>{BASE_CSS}</style>
</head>
<body>
<div class="wrap">
<a class="brand" href="{esc(prefix)}/public/epk"><span class="dot"></span>Olla Gitana</a>
{body}
</div>
</body>
</html>"""
    return HTMLResponse(content=page)


def _error_page(prefix: str, status_code: int, title: str, message: str) -> HTMLResponse:
    body = f"""<h1>{esc(title)}</h1>
<p class="muted">{esc(message)}</p>
<div class="actions"><a class="btn" href="{esc(prefix)}/public/epk">Volver al inicio</a></div>"""
    resp = _layout(title, prefix, body)
    resp.status_code = status_code
    return resp


# ---------------------------------------------------------------- Página de bolo

@router.get("/gig/{event_id}", response_class=HTMLResponse)
async def public_gig_page(event_id: str, request: Request, db: AsyncSession = Depends(get_db)):
    prefix = get_forwarded_prefix(request)
    event = await db.get(BandEvent, event_id)
    if not event:
        return _error_page(prefix, 404, "Bolo no encontrado", "Este concierto no existe o ha sido cancelado.")

    setlist = _parse_setlist(event)
    setlist_html = ""
    if setlist:
        items = []
        for item in setlist:
            if isinstance(item, dict):
                title = item.get("title", "")
                artist = item.get("artist", "")
                item_notes = item.get("notes")
                line = f'<div class="title">{esc(title)}</div><div class="artist">{esc(artist)}</div>'
                if item_notes:
                    line += f'<div class="muted" style="font-size:13px">{esc(item_notes)}</div>'
            else:
                line = f'<div class="title">{esc(item)}</div>'
            items.append(f"<li>{line}</li>")
        setlist_html = '<h2>Setlist</h2><div class="card"><ul class="clean">' + "".join(items) + "</ul></div>"

    buttons = []
    if event.ticket_url:
        buttons.append(f'<a class="btn" href="{esc(event.ticket_url)}" target="_blank" rel="noopener">Comprar entradas</a>')
    if event.merch_url:
        buttons.append(f'<a class="btn btn-ghost" href="{esc(event.merch_url)}" target="_blank" rel="noopener">Merchandising</a>')
    if event.tip_url:
        buttons.append(f'<a class="btn btn-ghost" href="{esc(event.tip_url)}" target="_blank" rel="noopener">Invitar a una ronda</a>')
    buttons_html = f'<div class="actions">{"".join(buttons)}</div>' if buttons else ""

    notes_html = f'<div class="notes">{esc(event.notes)}</div>' if event.notes else ""
    location_html = f'<div class="meta">📍 {esc(event.location)}</div>' if event.location else ""

    song_api = json.dumps(f"{prefix}/api/v1/public/song-request").replace("<", "\\u003c")
    event_id_js = json.dumps(event.id).replace("<", "\\u003c")

    body = f"""<span class="tag">Próximo concierto</span>
<h1>{esc(event.name)}</h1>
<div class="meta">📅 {esc(format_date_es(event.event_date))}</div>
{location_html}
{notes_html}
{buttons_html}
{setlist_html}

<h2>Pedir una canción</h2>
<div class="card">
  <form id="song-form">
    <label for="sr-title">Canción *</label>
    <input id="sr-title" name="title" maxlength="255" required placeholder="Título de la canción">
    <label for="sr-artist">Artista</label>
    <input id="sr-artist" name="artist" maxlength="255" placeholder="Artista o grupo">
    <label for="sr-requester">Tu nombre</label>
    <input id="sr-requester" name="requester" maxlength="120" placeholder="Opcional">
    <div class="actions" style="margin-bottom:0">
      <button class="btn" type="submit">Pedirla</button>
    </div>
  </form>
  <div id="song-msg" class="msg"></div>
</div>

<div class="footer">
  <a href="{esc(prefix)}/public/contratar">¿Quieres que toquemos en tu evento?</a>
  <a href="{esc(prefix)}/public/epk">Dossier de la banda</a>
  <a href="{esc(prefix)}/public/merch">Merch</a>
</div>

<script>
(function(){{
  var form = document.getElementById('song-form');
  var msg = document.getElementById('song-msg');
  var api = {song_api};
  var eventId = {event_id_js};
  form.addEventListener('submit', function(ev){{
    ev.preventDefault();
    msg.className = 'msg';
    var f = form.elements;
    var payload = {{
      event_id: eventId,
      title: f['title'].value.trim(),
      artist: f['artist'].value.trim() || null,
      requester: f['requester'].value.trim() || null
    }};
    if (!payload.title) {{ return; }}
    fetch(api, {{
      method: 'POST',
      headers: {{ 'Content-Type': 'application/json' }},
      body: JSON.stringify(payload)
    }}).then(function(r){{
      if (r.ok) {{
        msg.className = 'msg ok';
        msg.textContent = '¡Gracias! Hemos recibido tu petición.';
        form.reset();
      }} else {{
        msg.className = 'msg err';
        msg.textContent = 'No se pudo enviar la petición. Inténtalo de nuevo.';
      }}
    }}).catch(function(){{
      msg.className = 'msg err';
      msg.textContent = 'Sin conexión. Inténtalo de nuevo en unos segundos.';
    }});
  }});
}})();
</script>"""
    return _layout(f"{event.name} · Olla Gitana", prefix, body)


@router.get("/gig/{event_id}/qr.png")
async def public_gig_qr(
    event_id: str,
    request: Request,
    size: int = Query(360, ge=120, le=1200),
    db: AsyncSession = Depends(get_db),
):
    event = await db.get(BandEvent, event_id)
    if not event:
        raise HTTPException(status_code=404, detail="Evento no encontrado")
    prefix = get_forwarded_prefix(request)
    link = f"{prefix}/public/gig/{event.id}"
    return Response(content=make_qr_png(link, size=size), media_type="image/png")


# ---------------------------------------------------------------- EPK

@router.get("/epk", response_class=HTMLResponse)
async def public_epk_page(request: Request, db: AsyncSession = Depends(get_db)):
    prefix = get_forwarded_prefix(request)

    # Miembros
    members_result = await db.execute(select(BandMember).order_by(BandMember.created_at))
    members = members_result.scalars().all()
    if members:
        members_html = "".join(
            f'<li><div class="title">{esc(m.name)}</div><div class="artist">{esc(m.role or "Músico")}</div></li>'
            for m in members
        )
    else:
        members_html = "".join(
            f'<li><div class="title">{esc(m["name"])}</div><div class="artist">{esc(m["role"])}</div></li>'
            for m in DEFAULT_MEMBERS
        )

    # Repertorio
    songs_result = await db.execute(
        select(SongProposal).where(SongProposal.status == "en_repertorio").order_by(SongProposal.title)
    )
    songs = songs_result.scalars().all()
    if songs:
        song_items = []
        for song in songs:
            cover = ""
            if song.cover_url:
                cover = f'<img class="cover" src="{esc(song.cover_url)}" alt="{esc(song.title)}" loading="lazy">'
            preview_src = f"{prefix}/api/v1/repertoire/songs/{song.id}/preview"
            song_items.append(
                f'<li><div class="song">{cover}<div class="info">'
                f'<div class="title">{esc(song.title)}</div>'
                f'<div class="artist">{esc(song.artist)}</div>'
                f'</div></div>'
                f'<audio controls preload="none" src="{esc(preview_src)}"></audio></li>'
            )
        songs_html = '<ul class="clean">' + "".join(song_items) + "</ul>"
    else:
        songs_html = '<p class="muted">Pronto publicaremos aquí nuestro repertorio.</p>'

    # Próximos eventos
    upcoming = await _upcoming_events(db)
    if upcoming:
        event_items = []
        for ev in upcoming:
            loc = f' · {esc(ev.location)}' if ev.location else ""
            event_items.append(
                f'<li><a href="{esc(prefix)}/public/gig/{esc(ev.id)}">'
                f'<span class="title">{esc(ev.name)}</span></a>'
                f'<div class="artist">{esc(format_date_es(ev.event_date))}{loc}</div></li>'
            )
        events_html = '<ul class="clean">' + "".join(event_items) + "</ul>"
    else:
        events_html = '<p class="muted">No hay fechas anunciadas por ahora.</p>'

    # Contacto: WhatsApp si existe; si no mailto; si no hay ninguno, solo el formulario
    whatsapp_digits = re.sub(r"\D", "", settings.BOOKING_WHATSAPP or "")
    booking_email = (settings.BOOKING_EMAIL or "").strip()
    if whatsapp_digits:
        contact_btn = (
            f'<a class="btn" href="https://wa.me/{whatsapp_digits}" target="_blank" '
            f'rel="noopener">Escríbenos por WhatsApp</a>'
        )
    elif booking_email:
        contact_btn = (
            f'<a class="btn" href="mailto:{esc(booking_email)}">{esc("Escríbenos")}</a>'
        )
    else:
        contact_btn = ""

    body = f"""<span class="tag">Dossier · EPK</span>
<h1>Olla Gitana</h1>
<p>Olla Gitana es una banda de flamenco, rumba y fusión mediterránea. Llevamos a cualquier escenario un directo cálido y bailable: clásicos del flamenco, rumbas de siempre y temas propios, con voz, guitarras, percusión y muchas ganas de fiesta.</p>
<div class="actions">
  {contact_btn}
  <a class="btn{' btn-ghost' if contact_btn else ''}" href="{esc(prefix)}/public/contratar">Contratar un bolo</a>
</div>

<h2>La banda</h2>
<div class="card"><ul class="clean">{members_html}</ul></div>

<h2>Repertorio</h2>
<div class="card">{songs_html}</div>

<h2>Próximos conciertos</h2>
<div class="card">{events_html}</div>

<div class="footer">
  <a href="{esc(prefix)}/public/contratar">Contrataciones</a>
  <a href="{esc(prefix)}/public/merch">Merch</a>
</div>"""
    return _layout("Olla Gitana · Dossier de la banda", prefix, body)


# ---------------------------------------------------------------- Contratar

@router.get("/contratar", response_class=HTMLResponse)
async def public_booking_page(request: Request):
    prefix = get_forwarded_prefix(request)
    api = json.dumps(f"{prefix}/api/v1/public/booking").replace("<", "\\u003c")

    body = f"""<span class="tag">Contrataciones</span>
<h1>Contrata a Olla Gitana</h1>
<p class="muted">Cuéntanos qué necesitas y te responderemos lo antes posible.</p>
<div class="card">
  <form id="booking-form">
    <label for="bk-name">Nombre *</label>
    <input id="bk-name" name="name" maxlength="120" required placeholder="Tu nombre o empresa">
    <label for="bk-contact">Contacto *</label>
    <input id="bk-contact" name="contact" maxlength="160" required placeholder="Teléfono, email o WhatsApp">
    <label for="bk-date">Fecha del evento</label>
    <input id="bk-date" name="event_date" type="date">
    <label for="bk-location">Lugar</label>
    <input id="bk-location" name="location" maxlength="200" placeholder="Ciudad o local">
    <label for="bk-message">Mensaje</label>
    <textarea id="bk-message" name="message" maxlength="2000" placeholder="Tipo de evento, horario, presupuesto..."></textarea>
    <div class="hp" aria-hidden="true">
      <label for="bk-website">No rellenes este campo</label>
      <input id="bk-website" name="website" tabindex="-1" autocomplete="off">
    </div>
    <div class="actions" style="margin-bottom:0">
      <button class="btn" type="submit">Enviar solicitud</button>
    </div>
  </form>
  <div id="booking-msg" class="msg"></div>
</div>

<script>
(function(){{
  var form = document.getElementById('booking-form');
  var msg = document.getElementById('booking-msg');
  var api = {api};
  form.addEventListener('submit', function(ev){{
    ev.preventDefault();
    msg.className = 'msg';
    var f = form.elements;
    var payload = {{
      name: f['name'].value.trim(),
      contact: f['contact'].value.trim(),
      event_date: f['event_date'].value || null,
      location: f['location'].value.trim() || null,
      message: f['message'].value.trim() || null,
      website: f['website'].value
    }};
    if (!payload.name || !payload.contact) {{ return; }}
    fetch(api, {{
      method: 'POST',
      headers: {{ 'Content-Type': 'application/json' }},
      body: JSON.stringify(payload)
    }}).then(function(r){{
      if (r.ok) {{
        msg.className = 'msg ok';
        msg.textContent = '¡Gracias! Hemos recibido tu solicitud y te contactaremos pronto.';
        form.reset();
      }} else {{
        msg.className = 'msg err';
        msg.textContent = 'No se pudo enviar la solicitud. Revisa los datos e inténtalo de nuevo.';
      }}
    }}).catch(function(){{
      msg.className = 'msg err';
      msg.textContent = 'Sin conexión. Inténtalo de nuevo en unos segundos.';
    }});
  }});
}})();
</script>

<div class="footer">
  <a href="{esc(prefix)}/public/epk">Dossier de la banda</a>
  <a href="{esc(prefix)}/public/merch">Merch</a>
</div>"""
    return _layout("Contratar a Olla Gitana", prefix, body)


# ---------------------------------------------------------------- Merch

@router.get("/merch", response_class=HTMLResponse)
async def public_merch_page(request: Request, db: AsyncSession = Depends(get_db)):
    prefix = get_forwarded_prefix(request)

    links = []
    if settings.MERCH_URL:
        links.append(f'<a class="btn" href="{esc(settings.MERCH_URL)}" target="_blank" rel="noopener">Merchandising</a>')
    if settings.TICKETS_URL:
        links.append(f'<a class="btn btn-ghost" href="{esc(settings.TICKETS_URL)}" target="_blank" rel="noopener">Entradas</a>')
    if settings.TIP_URL:
        links.append(f'<a class="btn btn-ghost" href="{esc(settings.TIP_URL)}" target="_blank" rel="noopener">Propina</a>')

    upcoming = await _upcoming_events(db)
    events_with_tickets = [ev for ev in upcoming if ev.ticket_url]
    events_html = ""
    if events_with_tickets:
        items = []
        for ev in events_with_tickets:
            loc = f' · {esc(ev.location)}' if ev.location else ""
            items.append(
                f'<li><div class="title">{esc(ev.name)}</div>'
                f'<div class="artist">{esc(format_date_es(ev.event_date))}{loc}</div>'
                f'<div class="actions" style="margin:8px 0 0">'
                f'<a class="btn" href="{esc(ev.ticket_url)}" target="_blank" rel="noopener">Comprar entradas</a></div></li>'
            )
        events_html = '<h2>Entradas para próximos bolos</h2><div class="card"><ul class="clean">' + "".join(items) + "</ul></div>"

    has_any = bool(links) or bool(events_with_tickets)
    if has_any:
        links_html = f'<div class="actions">{"".join(links)}</div>' if links else ""
        content = f"""<h1>Tienda y merch</h1>
<p class="muted">Apoya a la banda con nuestro merchandising, entradas o una propina.</p>
{links_html}
{events_html}"""
    else:
        content = """<span class="tag">Merch</span>
<h1>Tienda y merch</h1>
<div class="card">
  <p><strong>Próximamente</strong></p>
  <p class="muted">Estamos preparando camisetas, discos y demás sorpresas. Mientras tanto, puedes escribirnos.</p>
  <div class="actions" style="margin-bottom:0">
    <a class="btn" href="{prefix}/public/contratar">Contactar</a>
  </div>
</div>""".replace("{prefix}", esc(prefix))

    body = content + f"""
<div class="footer">
  <a href="{esc(prefix)}/public/contratar">Contrataciones</a>
  <a href="{esc(prefix)}/public/epk">Dossier de la banda</a>
</div>"""
    return _layout("Olla Gitana · Merch", prefix, body)
