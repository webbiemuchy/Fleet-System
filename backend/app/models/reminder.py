from datetime import date, datetime

from sqlalchemy import CheckConstraint, Date, DateTime, ForeignKey, Integer, String, Text, UniqueConstraint, func
from sqlalchemy.orm import Mapped, mapped_column, relationship
from app.core.tenant import TenantMixin

from app.core.database import Base


class Reminder(TenantMixin, Base):
    __tablename__ = "reminders"
    __table_args__ = (
        UniqueConstraint("maintenance_id", name="uq_reminders_maintenance"),
        UniqueConstraint("document_id", name="uq_reminders_document"),
        UniqueConstraint("obligation_id", name="uq_reminders_obligation"),
        CheckConstraint("priority IN ('low', 'normal', 'high')", name="ck_reminders_priority"),
        CheckConstraint("status IN ('upcoming', 'due', 'overdue', 'completed', 'dismissed')", name="ck_reminders_status"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    category: Mapped[str] = mapped_column(String(24), nullable=False)
    title: Mapped[str] = mapped_column(String(140), nullable=False)
    description: Mapped[str] = mapped_column(Text, nullable=False)
    due_date: Mapped[date | None] = mapped_column(Date, nullable=True, index=True)
    due_mileage_km: Mapped[int | None] = mapped_column(Integer, nullable=True)
    priority: Mapped[str] = mapped_column(String(12), default="normal", server_default="normal")
    status: Mapped[str] = mapped_column(String(12), default="upcoming", server_default="upcoming")
    is_read: Mapped[bool] = mapped_column(default=False, server_default="false", nullable=False)
    vehicle_id: Mapped[int | None] = mapped_column(ForeignKey("vehicles.id", ondelete="SET NULL"), nullable=True)
    vehicle_registration_snapshot: Mapped[str | None] = mapped_column(String(32), nullable=True)
    driver_id: Mapped[int | None] = mapped_column(ForeignKey("drivers.id", ondelete="SET NULL"), nullable=True)
    driver_name_snapshot: Mapped[str | None] = mapped_column(String(120), nullable=True)
    maintenance_id: Mapped[int | None] = mapped_column(ForeignKey("maintenance_records.id", ondelete="CASCADE"), nullable=True)
    document_id: Mapped[int | None] = mapped_column(ForeignKey("vehicle_documents.id", ondelete="CASCADE"), nullable=True)
    obligation_id: Mapped[int | None] = mapped_column(ForeignKey("payment_obligations.id", ondelete="CASCADE"), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())

    vehicle = relationship("Vehicle")
    driver = relationship("Driver")
