"""Tests del contrato API v1.5.0 (votos 1-5, stats, ICS, QR, disponibilidad,
contratación, peticiones de canciones, páginas públicas y rate-limit)."""
import pytest
from httpx import AsyncClient, ASGITransport

from app.main import app
from app.core import ratelimit


def _client() -> AsyncClient:
    return AsyncClient(transport=ASGITransport(app=app), base_url="http://test")


async def _create_event(client: AsyncClient, **overrides) -> dict:
    payload = {
        "name": "Bolo QA v1.5",
        "event_date": "2099-06-15T21:30:00",
        "location": "Málaga",
        "notes": "Prueba de sonido 19:30",
        "setlist": [
            {"id": 1, "title": "Entre dos aguas", "artist": "Paco de Lucía"},
            {"id": 2, "title": "Volando voy", "artist": "Camarón"},
        ],
    }
    payload.update(overrides)
    res = await client.post("/api/v1/events", json=payload)
    assert res.status_code == 200, res.text
    return res.json()


@pytest.mark.asyncio
async def test_vote_rating_and_average_rating():
    async with _client() as client:
        res = await client.post("/api/v1/repertoire/songs", json={
            "title": "Voto Rating QA",
            "artist": "Artista QA",
            "proposed_by": "Tester",
        })
        assert res.status_code == 200
        song_id = res.json()["id"]
        try:
            # Voto con rating 5 -> liked True
            r1 = await client.post(f"/api/v1/repertoire/songs/{song_id}/vote", json={
                "user_name": "Ana", "rating": 5,
            })
            assert r1.status_code == 200
            d1 = r1.json()
            assert d1["average_rating"] == 5.0
            assert d1["yes_votes"] == 1 and d1["no_votes"] == 0
            v_ana = [v for v in d1["votes"] if v["user_name"] == "Ana"][0]
            assert v_ana["rating"] == 5 and v_ana["liked"] is True

            # Voto con rating 2 -> liked False; media 3.5
            r2 = await client.post(f"/api/v1/repertoire/songs/{song_id}/vote", json={
                "user_name": "Luis", "rating": 2,
            })
            assert r2.status_code == 200
            d2 = r2.json()
            assert d2["average_rating"] == 3.5
            assert d2["total_votes"] == 2
            assert d2["yes_votes"] == 1 and d2["no_votes"] == 1
            v_luis = [v for v in d2["votes"] if v["user_name"] == "Luis"][0]
            assert v_luis["rating"] == 2 and v_luis["liked"] is False

            # Solo liked=False -> rating 1
            r3 = await client.post(f"/api/v1/repertoire/songs/{song_id}/vote", json={
                "user_name": "Marta", "liked": False,
            })
            assert r3.status_code == 200
            d3 = r3.json()
            v_marta = [v for v in d3["votes"] if v["user_name"] == "Marta"][0]
            assert v_marta["rating"] == 1 and v_marta["liked"] is False
            assert d3["average_rating"] == round((5 + 2 + 1) / 3, 2)
            assert d3["total_votes"] == 3

            # Solo liked=True -> rating 5
            r4 = await client.post(f"/api/v1/repertoire/songs/{song_id}/vote", json={
                "user_name": "Pepe", "liked": True,
            })
            assert r4.status_code == 200
            v_pepe = [v for v in r4.json()["votes"] if v["user_name"] == "Pepe"][0]
            assert v_pepe["rating"] == 5 and v_pepe["liked"] is True

            # Re-votar actualiza el voto existente
            r5 = await client.post(f"/api/v1/repertoire/songs/{song_id}/vote", json={
                "user_name": "Ana", "rating": 1,
            })
            assert r5.status_code == 200
            d5 = r5.json()
            assert d5["total_votes"] == 4
            assert d5["average_rating"] == round((1 + 2 + 1 + 5) / 4, 2)

            # Validación de rango y cuerpo vacío
            bad0 = await client.post(f"/api/v1/repertoire/songs/{song_id}/vote", json={
                "user_name": "X", "rating": 0,
            })
            bad6 = await client.post(f"/api/v1/repertoire/songs/{song_id}/vote", json={
                "user_name": "X", "rating": 6,
            })
            empty = await client.post(f"/api/v1/repertoire/songs/{song_id}/vote", json={
                "user_name": "X",
            })
            assert bad0.status_code == 422
            assert bad6.status_code == 422
            assert empty.status_code == 422
        finally:
            await client.delete(f"/api/v1/repertoire/songs/{song_id}")


@pytest.mark.asyncio
async def test_stats_keys_and_content():
    async with _client() as client:
        res_song = await client.post("/api/v1/repertoire/songs", json={
            "title": "Stats Song QA", "artist": "Stats Artist",
            "proposed_by": "Tester Stats",
        })
        song_id = res_song.json()["id"]
        await client.post(f"/api/v1/repertoire/songs/{song_id}/vote", json={
            "user_name": "Votante Stats", "rating": 4,
        })
        try:
            res = await client.get("/api/v1/stats")
            assert res.status_code == 200
            data = res.json()

            assert set(data.keys()) >= {
                "songs", "votes", "members", "events", "stems", "chords",
                "top_songs", "generated_at",
            }
            assert set(data["songs"].keys()) >= {"total", "by_status", "with_preview", "avg_rating"}
            assert set(data["songs"]["by_status"].keys()) == {
                "propuesta", "para_ensayar", "en_repertorio", "descartada",
            }
            assert data["songs"]["total"] >= 1
            assert set(data["votes"].keys()) >= {"total", "per_member"}
            assert isinstance(data["votes"]["per_member"], list)
            member = [m for m in data["votes"]["per_member"] if m["name"] == "Votante Stats"]
            assert member and member[0]["votes"] >= 1
            assert "total" in data["members"]
            assert set(data["events"].keys()) >= {"total", "upcoming", "next"}
            assert isinstance(data["stems"]["total"], int)
            assert isinstance(data["stems"]["completed"], int)
            assert "analyzed" in data["chords"]
            assert isinstance(data["top_songs"], list)
            assert any(s["id"] == song_id for s in data["top_songs"])
            top = [s for s in data["top_songs"] if s["id"] == song_id][0]
            assert top["average_rating"] == 4.0
            assert top["total_votes"] == 1
            assert data["generated_at"]
            for song in data["top_songs"]:
                assert set(song.keys()) == {"id", "title", "artist", "average_rating", "total_votes"}
        finally:
            await client.delete(f"/api/v1/repertoire/songs/{song_id}")


@pytest.mark.asyncio
async def test_event_ticket_url_roundtrip():
    async with _client() as client:
        event = await _create_event(
            client,
            name="Bolo Ticket QA",
            ticket_url="https://entradas.example.com/bolo",
            merch_url="https://merch.example.com/bolo",
            tip_url="https://tip.example.com/bolo",
            fee="350 €",
            contact="contacto@example.com",
        )
        event_id = event["id"]
        try:
            assert event["ticket_url"] == "https://entradas.example.com/bolo"
            assert event["merch_url"] == "https://merch.example.com/bolo"
            assert event["tip_url"] == "https://tip.example.com/bolo"
            assert event["fee"] == "350 €"
            assert event["contact"] == "contacto@example.com"

            res = await client.get(f"/api/v1/events/{event_id}")
            assert res.status_code == 200
            got = res.json()
            assert got["ticket_url"] == "https://entradas.example.com/bolo"
            assert got["merch_url"] == "https://merch.example.com/bolo"
            assert got["tip_url"] == "https://tip.example.com/bolo"
            assert got["fee"] == "350 €"
            assert got["contact"] == "contacto@example.com"
        finally:
            await client.delete(f"/api/v1/events/{event_id}")


@pytest.mark.asyncio
async def test_event_calendar_ics():
    async with _client() as client:
        event = await _create_event(client, name="Bolo ICS QA", event_date="2099-07-04T22:15:00")
        event_id = event["id"]
        try:
            res = await client.get(f"/api/v1/events/{event_id}/calendar.ics")
            assert res.status_code == 200
            assert res.headers["content-type"].startswith("text/calendar")
            body = res.text
            assert "BEGIN:VEVENT" in body
            assert "END:VEVENT" in body
            assert "SUMMARY:Bolo ICS QA" in body
            assert "DTSTART:20990704T221500" in body
            assert "DTEND:20990705T001500" in body
            assert "LOCATION:Málaga" in body
            assert f"UID:{event_id}@ollagitana" in body
            assert "Entre dos aguas" in body

            all_res = await client.get("/api/v1/events/calendar.ics")
            assert all_res.status_code == 200
            assert all_res.headers["content-type"].startswith("text/calendar")
            assert "BEGIN:VEVENT" in all_res.text
            assert f"UID:{event_id}@ollagitana" in all_res.text

            missing = await client.get("/api/v1/events/no-existe-ics/calendar.ics")
            assert missing.status_code == 404
        finally:
            await client.delete(f"/api/v1/events/{event_id}")


@pytest.mark.asyncio
async def test_event_qr_png():
    async with _client() as client:
        event = await _create_event(client, name="Bolo QR QA")
        event_id = event["id"]
        try:
            res = await client.get(f"/api/v1/events/{event_id}/qr.png")
            assert res.status_code == 200
            assert res.headers["content-type"].startswith("image/png")
            assert res.content[:4] == b"\x89PNG"

            res_prefix = await client.get(
                f"/api/v1/events/{event_id}/qr.png?size=200",
                headers={"X-Forwarded-Prefix": "/olla"},
            )
            assert res_prefix.status_code == 200
            assert res_prefix.content[:4] == b"\x89PNG"

            bad_size = await client.get(f"/api/v1/events/{event_id}/qr.png?size=50")
            assert bad_size.status_code == 422

            missing = await client.get("/api/v1/events/no-existe-qr/qr.png")
            assert missing.status_code == 404

            pub_res = await client.get(f"/public/gig/{event_id}/qr.png")
            assert pub_res.status_code == 200
            assert pub_res.content[:4] == b"\x89PNG"

            pub_missing = await client.get("/public/gig/no-existe-qr/qr.png")
            assert pub_missing.status_code == 404
        finally:
            await client.delete(f"/api/v1/events/{event_id}")


@pytest.mark.asyncio
async def test_availability_crud():
    async with _client() as client:
        event = await _create_event(client, name="Bolo Disponibilidad QA", event_date="2099-08-20T20:00:00")
        event_id = event["id"]
        block_id = None
        try:
            res = await client.post("/api/v1/availability", json={
                "date_from": "2099-08-01",
                "date_to": "2099-08-10",
                "status": "libre",
                "note": "Vacaciones QA",
            })
            assert res.status_code == 200, res.text
            created = res.json()
            block_id = created["id"]
            assert created["date_from"] == "2099-08-01"
            assert created["date_to"] == "2099-08-10"
            assert created["status"] == "libre"
            assert created["note"] == "Vacaciones QA"

            listing = await client.get("/api/v1/availability")
            assert listing.status_code == 200
            data = listing.json()
            assert set(data.keys()) >= {"blocks", "events"}
            assert any(b["id"] == block_id for b in data["blocks"])
            assert any(e["id"] == event_id for e in data["events"])
            ev_item = [e for e in data["events"] if e["id"] == event_id][0]
            assert set(ev_item.keys()) == {"id", "name", "event_date", "location"}

            # Fecha inválida -> 400
            bad = await client.post("/api/v1/availability", json={"date_from": "31-12-2099"})
            assert bad.status_code == 400
            bad_range = await client.post("/api/v1/availability", json={
                "date_from": "2099-08-10", "date_to": "2099-08-01",
            })
            assert bad_range.status_code == 400

            deleted = await client.delete(f"/api/v1/availability/{block_id}")
            assert deleted.status_code == 200
            block_id = None

            listing2 = await client.get("/api/v1/availability")
            assert not any(b["date_from"] == "2099-08-01" for b in listing2.json()["blocks"])

            gone = await client.delete("/api/v1/availability/no-existe")
            assert gone.status_code == 404
        finally:
            if block_id:
                await client.delete(f"/api/v1/availability/{block_id}")
            await client.delete(f"/api/v1/events/{event_id}")


@pytest.mark.asyncio
async def test_public_booking_honeypot_and_crud():
    async with _client() as client:
        booking_id = None
        try:
            # Honeypot: website relleno -> 200 {ok:true} sin guardar
            trap = await client.post("/api/v1/public/booking", json={
                "name": "Bot Honeypot QA",
                "contact": "bot@example.com",
                "message": "spam",
                "website": "https://spam.example.com",
            })
            assert trap.status_code == 200
            assert trap.json() == {"ok": True}

            # Faltan campos obligatorios -> 422
            missing = await client.post("/api/v1/public/booking", json={"name": "Solo Nombre"})
            assert missing.status_code == 422

            # Límites de longitud -> 422
            too_long = await client.post("/api/v1/public/booking", json={
                "name": "x" * 121, "contact": "ok@example.com",
            })
            assert too_long.status_code == 422

            # Solicitud válida -> 201 {ok:true,id}
            res = await client.post("/api/v1/public/booking", json={
                "name": "Cliente QA",
                "contact": "cliente@example.com",
                "event_date": "2099-09-01",
                "location": "Málaga",
                "message": "Boda por la tarde",
            })
            assert res.status_code == 201, res.text
            data = res.json()
            assert data["ok"] is True
            booking_id = data["id"]
            assert booking_id

            # Listado (token vacío = abierto) con la solicitud, sin el honeypot
            listing = await client.get("/api/v1/bookings")
            assert listing.status_code == 200
            items = listing.json()
            ids = [b["id"] for b in items]
            assert booking_id in ids
            assert not any(b["name"] == "Bot Honeypot QA" for b in items)
            mine = [b for b in items if b["id"] == booking_id][0]
            assert mine["status"] == "nuevo"
            assert mine["location"] == "Málaga"

            # PATCH estado
            patched = await client.patch(f"/api/v1/bookings/{booking_id}", json={"status": "contactado"})
            assert patched.status_code == 200
            assert patched.json()["status"] == "contactado"

            bad_status = await client.patch(f"/api/v1/bookings/{booking_id}", json={"status": "inventado"})
            assert bad_status.status_code == 422

            # DELETE
            deleted = await client.delete(f"/api/v1/bookings/{booking_id}")
            assert deleted.status_code == 200
            booking_id = None
            listing2 = await client.get("/api/v1/bookings")
            assert all(b["id"] != data["id"] for b in listing2.json())
        finally:
            if booking_id:
                await client.delete(f"/api/v1/bookings/{booking_id}")


@pytest.mark.asyncio
async def test_public_song_request_and_crud():
    async with _client() as client:
        request_id = None
        try:
            res = await client.post("/api/v1/public/song-request", json={
                "event_id": "evento-qa-sr",
                "title": "Volando voy",
                "artist": "Camarón",
                "requester": "Público QA",
            })
            assert res.status_code == 201, res.text
            data = res.json()
            assert data["ok"] is True
            request_id = data["id"]

            missing = await client.post("/api/v1/public/song-request", json={"artist": "Sin título"})
            assert missing.status_code == 422

            listing = await client.get("/api/v1/song-requests?event_id=evento-qa-sr")
            assert listing.status_code == 200
            items = listing.json()
            assert any(r["id"] == request_id for r in items)
            mine = [r for r in items if r["id"] == request_id][0]
            assert mine["title"] == "Volando voy"
            assert mine["status"] == "nueva"

            other = await client.get("/api/v1/song-requests?event_id=otro-evento-que-no-existe")
            assert all(r["id"] != request_id for r in other.json())

            patched = await client.patch(f"/api/v1/song-requests/{request_id}", json={"status": "vista"})
            assert patched.status_code == 200
            assert patched.json()["status"] == "vista"

            bad = await client.patch(f"/api/v1/song-requests/{request_id}", json={"status": "rara"})
            assert bad.status_code == 422

            deleted = await client.delete(f"/api/v1/song-requests/{request_id}")
            assert deleted.status_code == 200
            request_id = None
            gone = await client.delete(f"/api/v1/song-requests/{data['id']}")
            assert gone.status_code == 404
        finally:
            if request_id:
                await client.delete(f"/api/v1/song-requests/{request_id}")


@pytest.mark.asyncio
async def test_rate_limit_returns_429(monkeypatch):
    monkeypatch.setattr(ratelimit, "PUBLIC_LIMIT", 2)
    ip = "198.51.100.77"
    headers = {"X-Forwarded-For": f"{ip}, 10.0.0.1"}
    async with _client() as client:
        statuses = []
        for _ in range(3):
            res = await client.post(
                "/api/v1/public/booking",
                json={"name": "RL", "contact": "rl@example.com", "website": "honeypot"},
                headers=headers,
            )
            statuses.append(res.status_code)
            if res.status_code == 429:
                assert res.json()["detail"] == "Demasiadas peticiones. Inténtalo en unos segundos."
        assert statuses == [200, 200, 429]


def test_rate_limit_buckets_and_sliding_window():
    # Límites por defecto
    assert ratelimit.limit_for_path("/api/v1/public/booking") == (20, "public")
    assert ratelimit.limit_for_path("/api/v1/public/song-request") == (20, "public")
    assert ratelimit.limit_for_path("/api/v1/repertoire/spotify/search") == (60, "heavy")
    assert ratelimit.limit_for_path("/api/v1/lyrics/get") == (60, "heavy")
    assert ratelimit.limit_for_path("/api/v1/chords/search") == (60, "heavy")
    assert ratelimit.limit_for_path("/api/v1/repertoire/songs") == (None, None)

    limiter = ratelimit.SlidingWindowLimiter()
    key = ("public", "203.0.113.5")
    assert limiter.check(key, limit=2, window=60, now=100.0) is True
    assert limiter.check(key, limit=2, window=60, now=101.0) is True
    assert limiter.check(key, limit=2, window=60, now=102.0) is False
    # Pasada la ventana deslizante vuelve a permitir
    assert limiter.check(key, limit=2, window=60, now=161.0) is True


@pytest.mark.asyncio
async def test_public_pages():
    async with _client() as client:
        event = await _create_event(
            client,
            name="Bolo Público QA <b>",
            event_date="2099-10-24T21:00:00",
            location="Torremolinos",
            notes="Prueba de sonido 19:30",
            ticket_url="https://entradas.example.com/qa",
            merch_url="https://merch.example.com/qa",
            tip_url="https://tip.example.com/qa",
        )
        event_id = event["id"]

        song_res = await client.post("/api/v1/repertoire/songs", json={
            "title": "Tema Público QA",
            "artist": "Olla Gitana",
            "cover_url": "https://img.example.com/cover.jpg",
            "preview_url": "https://audio.example.com/preview.mp3",
        })
        song_id = song_res.json()["id"]
        await client.patch(f"/api/v1/repertoire/songs/{song_id}/status", json={"status": "en_repertorio"})

        try:
            # Página del bolo
            gig = await client.get(f"/public/gig/{event_id}")
            assert gig.status_code == 200
            assert gig.headers["content-type"].startswith("text/html")
            html_text = gig.text
            assert "Bolo Público QA &lt;b&gt;" in html_text
            assert "<b>" not in html_text  # contenido de usuario escapado
            assert "Pedir una canción" in html_text
            assert "Setlist" in html_text
            assert "Entre dos aguas" in html_text
            assert "Torremolinos" in html_text
            assert "24 de octubre de 2099" in html_text
            assert "https://entradas.example.com/qa" in html_text
            assert "https://merch.example.com/qa" in html_text
            assert "https://tip.example.com/qa" in html_text
            assert 'href="/public/contratar"' in html_text
            assert 'href="/public/epk"' in html_text
            assert "/api/v1/public/song-request" in html_text

            # Prefijo X-Forwarded-Prefix en todos los enlaces
            gig_pref = await client.get(
                f"/public/gig/{event_id}", headers={"X-Forwarded-Prefix": "/olla"}
            )
            assert gig_pref.status_code == 200
            assert "/olla/public/contratar" in gig_pref.text
            assert "/olla/public/epk" in gig_pref.text
            assert "/olla/api/v1/public/song-request" in gig_pref.text

            # Bolo inexistente -> 404 HTML
            missing = await client.get("/public/gig/no-existe")
            assert missing.status_code == 404
            assert "text/html" in missing.headers["content-type"]

            # EPK
            epk = await client.get("/public/epk")
            assert epk.status_code == 200
            epk_text = epk.text
            assert "Olla Gitana" in epk_text
            assert "Repertorio" in epk_text
            assert "Tema Público QA" in epk_text
            assert f"/api/v1/repertoire/songs/{song_id}/preview" in epk_text
            assert "<audio" in epk_text
            assert "https://img.example.com/cover.jpg" in epk_text
            assert "Bolo Público QA &lt;b&gt;" in epk_text
            assert "Contratar un bolo" in epk_text
            assert "/public/contratar" in epk_text

            epk_pref = await client.get("/public/epk", headers={"X-Forwarded-Prefix": "/olla"})
            assert f"/olla/api/v1/repertoire/songs/{song_id}/preview" in epk_pref.text
            assert "/olla/public/contratar" in epk_pref.text

            # Contratar
            contratar = await client.get("/public/contratar")
            assert contratar.status_code == 200
            assert "Contrata a Olla Gitana" in contratar.text
            assert 'name="name"' in contratar.text
            assert 'name="contact"' in contratar.text
            assert 'name="website"' in contratar.text  # honeypot oculto
            assert "/api/v1/public/booking" in contratar.text
            assert "Enviar solicitud" in contratar.text

            # Merch (hay un evento con ticket_url)
            merch = await client.get("/public/merch")
            assert merch.status_code == 200
            assert "Merch" in merch.text
            assert "Bolo Público QA &lt;b&gt;" in merch.text
            assert "https://entradas.example.com/qa" in merch.text
            assert "Comprar entradas" in merch.text

            # Sin eventos con entradas ni enlaces -> "Próximamente"
            await client.delete(f"/api/v1/events/{event_id}")
            event_id = None
            merch_empty = await client.get("/public/merch")
            assert merch_empty.status_code == 200
            assert "Próximamente" in merch_empty.text
            assert "/public/contratar" in merch_empty.text
        finally:
            if event_id:
                await client.delete(f"/api/v1/events/{event_id}")
            await client.delete(f"/api/v1/repertoire/songs/{song_id}")
