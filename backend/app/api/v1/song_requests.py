from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field
from sqlalchemy import select, desc
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.database import get_db
from app.core.security import require_api_token
from app.models.song_request import SongRequest

router = APIRouter(prefix="/song-requests", tags=["Song Requests"])


class SongRequestStatusUpdateSchema(BaseModel):
    status: str = Field(..., pattern="^(nueva|vista|añadida|descartada)$")


def format_song_request(req: SongRequest) -> dict:
    return {
        "id": req.id,
        "event_id": req.event_id,
        "title": req.title,
        "artist": req.artist,
        "requester": req.requester,
        "status": req.status,
        "created_at": req.created_at.isoformat() if req.created_at else None,
    }


@router.get("")
async def list_song_requests(
    event_id: Optional[str] = Query(None, description="Filtrar por evento"),
    db: AsyncSession = Depends(get_db),
    _: None = Depends(require_api_token),
):
    query = select(SongRequest).order_by(desc(SongRequest.created_at))
    if event_id:
        query = query.filter(SongRequest.event_id == event_id)
    result = await db.execute(query)
    return [format_song_request(r) for r in result.scalars().all()]


@router.patch("/{request_id}")
async def update_song_request_status(
    request_id: str,
    payload: SongRequestStatusUpdateSchema,
    db: AsyncSession = Depends(get_db),
    _: None = Depends(require_api_token),
):
    req = await db.get(SongRequest, request_id)
    if not req:
        raise HTTPException(status_code=404, detail="Petición de canción no encontrada")
    req.status = payload.status
    await db.commit()
    await db.refresh(req)
    return format_song_request(req)


@router.delete("/{request_id}")
async def delete_song_request(
    request_id: str,
    db: AsyncSession = Depends(get_db),
    _: None = Depends(require_api_token),
):
    req = await db.get(SongRequest, request_id)
    if not req:
        raise HTTPException(status_code=404, detail="Petición de canción no encontrada")
    await db.delete(req)
    await db.commit()
    return {"message": "Petición eliminada", "id": request_id}
