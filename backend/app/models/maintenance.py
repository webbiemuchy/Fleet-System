from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import CheckConstraint, Date, DateTime, ForeignKey, Integer, Numeric, String, Text, func
from sqlalchemy.orm import Mapped, mapped_column, relationship
from app.core.tenant import TenantMixin

from app.core.database import Base


class MaintenanceRecord(TenantMixin, Base):
    __tablename__ = "maintenance_records"
    __table_args__ = (
        CheckConstraint("status IN ('scheduled', 'in_progress', 'completed', 'cancelled')", name="ck_maintenance_status"),
        CheckConstraint("current_mileage_km IS NULL OR current_mileage_km >= 0", name="ck_maintenance_mileage_nonnegative"),
        CheckConstraint("next_service_mileage_km IS NULL OR next_service_mileage_km >= 0", name="ck_maintenance_next_mileage_nonnegative"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    vehicle_id: Mapped[int | None] = mapped_column(
        ForeignKey("vehicles.id", ondelete="SET NULL"), nullable=True, index=True
    )
    category: Mapped[str] = mapped_column(String(40), nullable=False)
    description: Mapped[str] = mapped_column(String(200), nullable=False)
    service_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    current_mileage_km: Mapped[int | None] = mapped_column(Integer, nullable=True)
    next_service_mileage_km: Mapped[int | None] = mapped_column(Integer, nullable=True)
    next_service_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    estimated_cost: Mapped[Decimal | None] = mapped_column(Numeric(10, 2), nullable=True)
    actual_cost: Mapped[Decimal | None] = mapped_column(Numeric(10, 2), nullable=True)
    status: Mapped[str] = mapped_column(String(16), default="scheduled", server_default="scheduled")
    notes: Mapped[str | None] = mapped_column(Text, nullable=True)
    vehicle_registration_snapshot: Mapped[str] = mapped_column(String(32), default="Deleted vehicle")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())

    vehicle = relationship("Vehicle")
