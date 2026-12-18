import uuid
from datetime import datetime, timezone
from sqlalchemy import Column, String, DateTime, Text
from app.core.database import Base


class BandAvailability(Base):
    __tablename__ = "band_availability"

    id = Column(String(36), primary_key=True, default=lambda: str(uuid.uuid4()))
    date_from = Column(String(10), nullable=False)  # YYYY-MM-DD
    date_to = Column(String(10), nullable=True)     # YYYY-MM-DD (opcional)
    status = Column(String(20), nullable=False, default="ocupado")  # ocupado | libre
    note = Column(Text, nullable=True)
    created_at = Column(DateTime, default=lambda: datetime.now(timezone.utc))
