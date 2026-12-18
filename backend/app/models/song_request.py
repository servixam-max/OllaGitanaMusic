import uuid
from datetime import datetime, timezone
from sqlalchemy import Column, String, DateTime
from app.core.database import Base


class SongRequest(Base):
    __tablename__ = "song_requests"

    id = Column(String(36), primary_key=True, default=lambda: str(uuid.uuid4()))
    event_id = Column(String(64), nullable=True, index=True)
    title = Column(String(255), nullable=False)
    artist = Column(String(255), nullable=True)
    requester = Column(String(120), nullable=True)
    status = Column(String(20), nullable=False, default="nueva")  # nueva | vista | añadida | descartada
    created_at = Column(DateTime, default=lambda: datetime.now(timezone.utc))
