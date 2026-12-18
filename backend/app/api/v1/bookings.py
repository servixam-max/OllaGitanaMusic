from typing import Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy import select, desc
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.database import get_db
from app.core.security import require_api_token
from app.models.booking import BookingRequest

router = APIRouter(prefix="/bookings", tags=["Booking Requests"])


class BookingStatusUpdateSchema(BaseModel):
    status: str = Field(..., pattern="^(nuevo|contactado|confirmado|descartado)$")


def format_booking(booking: BookingRequest) -> dict:
    return {
        "id": booking.id,
        "name": booking.name,
        "contact": booking.contact,
        "event_date": booking.event_date,
        "location": booking.location,
        "message": booking.message,
        "status": booking.status,
        "created_at": booking.created_at.isoformat() if booking.created_at else None,
    }


@router.get("")
async def list_bookings(
    db: AsyncSession = Depends(get_db),
    _: None = Depends(require_api_token),
):
    """Lista todas las solicitudes de contratación, más recientes primero."""
    result = await db.execute(select(BookingRequest).order_by(desc(BookingRequest.created_at)))
    return [format_booking(b) for b in result.scalars().all()]


@router.patch("/{booking_id}")
async def update_booking_status(
    booking_id: str,
    payload: BookingStatusUpdateSchema,
    db: AsyncSession = Depends(get_db),
    _: None = Depends(require_api_token),
):
    booking = await db.get(BookingRequest, booking_id)
    if not booking:
        raise HTTPException(status_code=404, detail="Solicitud de contratación no encontrada")
    booking.status = payload.status
    await db.commit()
    await db.refresh(booking)
    return format_booking(booking)


@router.delete("/{booking_id}")
async def delete_booking(
    booking_id: str,
    db: AsyncSession = Depends(get_db),
    _: None = Depends(require_api_token),
):
    booking = await db.get(BookingRequest, booking_id)
    if not booking:
        raise HTTPException(status_code=404, detail="Solicitud de contratación no encontrada")
    await db.delete(booking)
    await db.commit()
    return {"message": "Solicitud eliminada", "id": booking_id}
