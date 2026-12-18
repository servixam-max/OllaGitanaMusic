# API v1.5.0 — Novedades

Esta versión añade votos por estrellas (1–5), estadísticas, calendario ICS, códigos QR,
disponibilidad, solicitudes de contratación y peticiones de canciones, páginas públicas
(bolo, EPK, contratación y merch) y rate-limit por IP.

> Compatibilidad: se mantienen `yes_votes`, `no_votes`, `total_votes` y los votos `liked`.
> La retrocompatibilidad de `POST /api/v1/repertoire/songs/{id}/vote` con `{user_name, liked}`
> sigue funcionando.

---

## 1. Votos 1–5 y media real

`format_song()` (en `repertoire`) ahora devuelve:

- `average_rating`: media de `votes[].rating` redondeada a 2 decimales (`0.0` si no hay votos con `rating`).
- `votes[]`: cada voto incluye `rating` (1–5) y `liked` (bool).

`SongProposal.average_rating` calcula la media real de las valoraciones con `rating`
no nulo (antes devolvía `0.0` fijo).

### `POST /api/v1/repertoire/songs/{song_id}/vote`

Acepta:

```json
{ "user_name": "Carlos (Guitarra)", "rating": 4 }
```

- Si viene `rating` (entero 1–5): guarda `rating` y `liked = (rating >= 4)`.
- Si solo viene `liked` (`true`/`false`): guarda `rating = 5` si `liked`, `1` si no.
- Si no viene ninguno de los dos, o `rating` está fuera de 1–5: `422`.
- Re-votar el mismo `user_name` (sin distinguir mayúsculas) actualiza su voto.

Respuesta: el objeto canción formateado (mismo esquema que `GET /api/v1/repertoire/songs`).

---

## 2. Estadísticas

### `GET /api/v1/stats`

```json
{
  "songs": {
    "total": 12,
    "by_status": { "propuesta": 3, "para_ensayar": 2, "en_repertorio": 6, "descartada": 1 },
    "with_preview": 8,
    "avg_rating": 4.25
  },
  "votes": {
    "total": 30,
    "per_member": [ { "name": "Champi", "votes": 10, "proposals": 4 } ]
  },
  "members": { "total": 4 },
  "events": {
    "total": 5,
    "upcoming": 2,
    "next": { "id": "uuid", "name": "Bolo", "event_date": "2026-12-31T22:00:00" }
  },
  "stems": { "total": 7, "completed": 6 },
  "chords": { "analyzed": 3 },
  "top_songs": [
    { "id": 1, "title": "Tema", "artist": "Artista", "average_rating": 4.8, "total_votes": 5 }
  ],
  "generated_at": "2026-12-18T12:00:00+00:00"
}
```

- `top_songs`: top 5 por media con al menos un voto con `rating`.
- `events.next`: `null` si no hay eventos futuros.

---

## 3. Eventos: enlaces y datos del bolo

`BandEvent` añade las columnas (con migración ligera automática en bases existentes):

| Columna      | Tipo          |
|--------------|---------------|
| `ticket_url` | VARCHAR(1024) |
| `merch_url`  | VARCHAR(1024) |
| `tip_url`    | VARCHAR(1024) |
| `fee`        | VARCHAR(100)  |
| `contact`    | VARCHAR(255)  |

`EventCreateSchema`, `EventUpdateSchema` y `format_event` aceptan y devuelven estos
campos (todos opcionales).

---

## 4. Calendario ICS

### `GET /api/v1/events/{event_id}/calendar.ics`

- `Content-Type: text/calendar; charset=utf-8`.
- `VEVENT` con `UID: {id}@ollagitana`, `SUMMARY` = nombre, `LOCATION` = lugar,
  `DESCRIPTION` con notas y setlist.
- `DTSTART`/`DTEND` a partir de `event_date` ISO (`YYYY-MM-DDTHH:MM:SS`) como hora local
  flotante (sin zona); duración por defecto 2 horas. Fechas sin hora se emiten como día completo.
- `404` si el evento no existe.

### `GET /api/v1/events/calendar.ics`

Un `VEVENT` por cada evento de la banda.

Funciona con y sin cabecera `X-Forwarded-Prefix`.

---

## 5. Código QR del bolo

### `GET /api/v1/events/{event_id}/qr.png?size=360`

- Devuelve `image/png` (generado con `segno`).
- Codifica `{prefijo}/public/gig/{event_id}`, donde `{prefijo}` es la cabecera
  `X-Forwarded-Prefix` (p. ej. `/olla`) o `""`.
- `size`: px aproximados, `120..1200`, por defecto `360`.
- `404` si el evento no existe.

También disponible en `GET /public/gig/{event_id}/qr.png` (mismos parámetros).

---

## 6. Disponibilidad

Tabla `band_availability`: `id` (uuid str), `date_from` (`YYYY-MM-DD`),
`date_to` (nullable), `status` (`ocupado` | `libre`, por defecto `ocupado`),
`note` (nullable), `created_at`.

### `GET /api/v1/availability` (público)

```json
{
  "blocks": [ { "id": "uuid", "date_from": "2026-08-01", "date_to": "2026-08-10", "status": "libre", "note": "Vacaciones" } ],
  "events": [ { "id": "uuid", "name": "Bolo", "event_date": "2026-09-01T21:00:00", "location": "Málaga" } ]
}
```

`events` incluye los eventos desde hoy en adelante.

### `POST /api/v1/availability` (token)

Body: `{ "date_from": "YYYY-MM-DD", "date_to": "YYYY-MM-DD?", "status": "ocupado|libre?", "note": "?" }`.
Valida formato de fechas y rango (`date_to >= date_from`); devuelve `400` si son inválidas.

### `DELETE /api/v1/availability/{id}` (token)

`404` si no existe.

---

## 7. Solicitudes de contratación

Tabla `booking_requests`: `id` (uuid str), `name`, `contact`, `event_date` (nullable),
`location` (nullable), `message` (nullable), `status` (`nuevo` | `contactado` |
`confirmado` | `descartado`, por defecto `nuevo`), `created_at`.

### `POST /api/v1/public/booking` (público, rate-limited)

```json
{ "name": "Ana", "contact": "600000000", "event_date": "2026-09-01", "location": "Málaga", "message": "Boda", "website": "" }
```

- Honeypot: si `website` viene relleno responde `200 { "ok": true }` sin guardar.
- `name` y `contact` obligatorios (`422` si faltan o están vacíos).
- Límites: `name <= 120`, `contact <= 160`, `location <= 200`, `message <= 2000` (`422` si se exceden).
- Respuesta: `201 { "ok": true, "id": "<uuid>" }`.

### `GET /api/v1/bookings` (token)

Lista ordenada por `created_at` descendente.

### `PATCH /api/v1/bookings/{id}` (token)

Body `{ "status": "nuevo|contactado|confirmado|descartado" }`.

### `DELETE /api/v1/bookings/{id}` (token)

---

## 8. Peticiones de canciones

Tabla `song_requests`: `id` (uuid str), `event_id` (nullable), `title` (obligatorio),
`artist` (nullable), `requester` (nullable), `status` (`nueva` | `vista` | `añadida` |
`descartada`, por defecto `nueva`), `created_at`.

### `POST /api/v1/public/song-request` (público, rate-limited)

Body `{ "event_id": "?", "title": "Volando voy", "artist": "Camarón", "requester": "?" }`.
Respuesta: `201 { "ok": true, "id": "<uuid>" }`. `422` si falta `title`.

### `GET /api/v1/song-requests?event_id=` (token)

Lista descendente (filtrable por `event_id`).

### `PATCH /api/v1/song-requests/{id}` (token)

Body `{ "status": "nueva|vista|añadida|descartada" }`.

### `DELETE /api/v1/song-requests/{id}` (token)

---

## 9. Páginas HTML públicas

Todas son HTML autocontenido (CSS inline, móvil primero, sin JS externo), usan el prefijo
de `X-Forwarded-Prefix` en todos los enlaces, formularios y `fetch`, y escapan el contenido
de usuario con `html.escape`. Estética oscura/dorada (`#121214` fondo, `#E5A93C` acento).

| Ruta | Descripción |
|------|-------------|
| `GET /public/gig/{event_id}` | Página del bolo: nombre, fecha en es-ES, lugar, notas, setlist, botones de entradas/merch/propina, formulario «Pedir una canción» y enlaces a contratar y EPK. `404` HTML si no existe. |
| `GET /public/gig/{event_id}/qr.png` | QR PNG del enlace público del bolo. |
| `GET /public/epk` | Dossier: «Olla Gitana», descripción, miembros, temas `en_repertorio` con `<audio controls src="{prefijo}/api/v1/repertoire/songs/{id}/preview">` y portada, próximos eventos y botón de contacto. |
| `GET /public/contratar` | Formulario de contratación (con honeypot `website`) que hace `fetch` a `/api/v1/public/booking`. |
| `GET /public/merch` | Enlaces configurados de merch/entradas/propina y eventos con `ticket_url`; si no hay nada muestra «Próximamente» y enlace a contratar. |

Variables de entorno para las páginas públicas:

- `BOOKING_WHATSAPP`: si existe, el botón de contacto del EPK apunta a `https://wa.me/{número}`.
  Si no, usa `mailto:{BOOKING_EMAIL}` (con `BOOKING_EMAIL` vacío si no se define).
- `BOOKING_EMAIL`: email de contacto.
- `MERCH_URL`, `TICKETS_URL`, `TIP_URL`: enlaces de la página `/public/merch`.

---

## 10. Rate-limit

Middleware en memoria por IP (ventana deslizante de 60 s) en `backend/app/core/ratelimit.py`:

| Rutas | Límite |
|-------|--------|
| `/api/v1/public/*` | 20 req/min |
| `/api/v1/repertoire/spotify/search`, `/api/v1/lyrics/*`, `/api/v1/chords/search` | 60 req/min |

- IP: primera de `X-Forwarded-For` o `request.client.host`.
- Al superar el límite: `429 { "detail": "Demasiadas peticiones. Inténtalo en unos segundos." }`.

---

## 11. Autenticación (token)

Con `API_TOKEN` configurado, exigen cabecera `X-API-Token`:

- `GET/PATCH/DELETE /api/v1/bookings*`
- `GET/PATCH/DELETE /api/v1/song-requests*`
- `POST/DELETE /api/v1/availability`
- `GET/POST /api/v1/admin/sync-web`

Si `API_TOKEN` está vacío, no bloquea ninguna (modo red local).

---

## 12. Cambios internos

- `chords.py`: el análisis de acordes (`extract_chords_from_audio` y reanálisis) se ejecuta
  con `starlette.concurrency.run_in_threadpool` para no bloquear el event loop.
- `database.py`: `PRAGMA journal_mode=WAL` y `PRAGMA busy_timeout=5000` al conectar en SQLite;
  `get_db()` hace `rollback` si el handler lanza una excepción.
- `main.py`: `tar.extractall(path=temp_dir, filter="data")` al sincronizar la PWA.
- `config.py`: `VERSION = "1.5.0"`.
- `requirements.txt`: añadido `segno>=1.6`.

---

## 13. Scripts

- `scripts/backup_db.sh`: copia online con `sqlite3 .backup` a
  `/Users/servimac/backups/ollagitana/olla_gitana-YYYYMMDD-HHMMSS.db`, conserva las 14
  últimas, registra en `/Users/servimac/logs/ollagitana/backup.log`. Acepta `DB_PATH` y
  `BACKUP_DIR` (y `LOG_PATH`, `KEEP`) por entorno.
- `scripts/telegram_bot.py`: bot mínimo de polling con `httpx` (`TELEGRAM_BOT_TOKEN`,
  `API_BASE` por defecto `http://127.0.0.1:8005`, `API_TOKEN` opcional). Comandos:
  `/repertorio`, `/proponer <título> - <artista>`, `/votar <id> <1-5>`, `/eventos`,
  `/stats`, `/ayuda`.
