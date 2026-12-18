import uuid
from datetime import datetime, timezone
from sqlalchemy import Column, String, DateTime, Text
from app.core.database import Base


class BookingRequest(Base):
    __tablename__ = "booking_requests"

    id = Column(String(36), primary_key=True, default=lambda: str(uuid.uuid4()))
    name = Column(String(120), nullable=False)
    contact = Column(String(160), nullable=False)
    event_date = Column(String(50), nullable=True)
    location = Column(String(200), nullable=True)
    message = Column(Text, nullable=True)
    status = Column(String(20), nullable=False, default="nuevo")  # nuevo | contactado | confirmado | descartado
    created_at = Column(DateTime, default=lambda: datetime.now(timezone.utc))
