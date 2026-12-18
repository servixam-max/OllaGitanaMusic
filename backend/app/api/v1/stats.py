from datetime import datetime, timezone
from typing import Optional

from fastapi import APIRouter, Depends
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.database import get_db
from app.models.analyzed_song import AnalyzedSong
from app.models.event import BandEvent
from app.models.member import BandMember
from app.models.repertoire import SongProposal, SongVote
from app.models.stem_task import StemTask

router = APIRouter(tags=["Stats"])

STATUSES = ("propuesta", "para_ensayar", "en_repertorio", "descartada")


def _parse_event_dt(raw: Optional[str]) -> Optional[datetime]:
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


@router.get("/stats")
async def get_stats(db: AsyncSession = Depends(get_db)):
    """Estadísticas agregadas de la banda (público / panel de control)."""
    songs_result = await db.execute(
        select(SongProposal).options(selectinload(SongProposal.votes))
    )
    songs = songs_result.scalars().all()

    by_status = {key: 0 for key in STATUSES}
    all_ratings = []
    votes_total = 0
    per_member: dict = {}

    def member_entry(name: str) -> dict:
        key = name.strip().lower()
        entry = per_member.get(key)
        if entry is None:
            entry = {"name": name.strip(), "votes": 0, "proposals": 0}
            per_member[key] = entry
        return entry

    for song in songs:
        if song.status in by_status:
            by_status[song.status] += 1
        if song.proposed_by and song.proposed_by.strip():
            member_entry(song.proposed_by)["proposals"] += 1
        for vote in song.votes:
            votes_total += 1
            if vote.user_name and vote.user_name.strip():
                member_entry(vote.user_name)["votes"] += 1
            if vote.rating is not None:
                all_ratings.append(vote.rating)

    with_preview = sum(1 for s in songs if s.preview_url or s.spotify_id)
    avg_rating = round(sum(all_ratings) / len(all_ratings), 2) if all_ratings else 0.0

    per_member_list = sorted(
        per_member.values(),
        key=lambda m: (-m["votes"], -m["proposals"], m["name"].lower()),
    )

    # Miembros
    members_result = await db.execute(select(BandMember))
    members_total = len(members_result.scalars().all())

    # Eventos
    events_result = await db.execute(select(BandEvent))
    events = events_result.scalars().all()
    now = datetime.now(timezone.utc).replace(tzinfo=None)
    upcoming = []
    for event in events:
        dt = _parse_event_dt(event.event_date)
        if dt is not None and dt >= now:
            upcoming.append((dt, event))
    upcoming.sort(key=lambda pair: pair[0])
    next_event = None
    if upcoming:
        _, ev = upcoming[0]
        next_event = {"id": ev.id, "name": ev.name, "event_date": ev.event_date}

    # Stems
    stems_result = await db.execute(select(StemTask))
    stems = stems_result.scalars().all()
    stems_completed = sum(1 for t in stems if t.status == "completed")

    # Acordes analizados
    chords_result = await db.execute(select(AnalyzedSong))
    chords_analyzed = len(chords_result.scalars().all())

    # Top 5 por media con al menos un voto con rating
    rated_songs = [
        s for s in songs
        if any(v.rating is not None for v in s.votes)
    ]
    rated_songs.sort(key=lambda s: (s.average_rating, s.total_votes), reverse=True)
    top_songs = [
        {
            "id": s.id,
            "title": s.title,
            "artist": s.artist,
            "average_rating": round(s.average_rating, 2),
            "total_votes": s.total_votes,
        }
        for s in rated_songs[:5]
    ]

    return {
        "songs": {
            "total": len(songs),
            "by_status": by_status,
            "with_preview": with_preview,
            "avg_rating": avg_rating,
        },
        "votes": {
            "total": votes_total,
            "per_member": per_member_list,
        },
        "members": {"total": members_total},
        "events": {
            "total": len(events),
            "upcoming": len(upcoming),
            "next": next_event,
        },
        "stems": {"total": len(stems), "completed": stems_completed},
        "chords": {"analyzed": chords_analyzed},
        "top_songs": top_songs,
        "generated_at": datetime.now(timezone.utc).isoformat(),
    }
