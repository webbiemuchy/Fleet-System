from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import (
    CheckConstraint,
    Date,
    DateTime,
    JSON,
    Numeric,
    Integer,
    String,
    Text,
    UniqueConstraint,
    func,
    text,
)
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.core.tenant import TenantMixin


class Vehicle(TenantMixin, Base):
    __tablename__ = "vehicles"
    __table_args__ = (
        CheckConstraint("year BETWEEN 1886 AND 2100", name="ck_vehicles_year"),
        CheckConstraint(
            "odometer_km IS NULL OR odometer_km >= 0",
            name="ck_vehicles_odometer_nonnegative",
        ),
        CheckConstraint(
            "status IN ('active', 'maintenance', 'inactive')",
            name="ck_vehicles_status",
        ),
        UniqueConstraint("organization_id", "registration", name="uq_vehicles_org_registration"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    registration: Mapped[str] = mapped_column(String(32))
    make: Mapped[str] = mapped_column(String(80))
    model: Mapped[str] = mapped_column(String(80))
    year: Mapped[int] = mapped_column(Integer)
    status: Mapped[str] = mapped_column(
        String(20), default="active", server_default=text("'active'")
    )
    odometer_km: Mapped[int | None] = mapped_column(Integer, nullable=True)
    vehicle_type: Mapped[str | None] = mapped_column(String(60), nullable=True)
    purchase_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    license_expiry: Mapped[date | None] = mapped_column(Date, nullable=True)
    insurance_expiry: Mapped[date | None] = mapped_column(Date, nullable=True)
    vin: Mapped[str | None] = mapped_column(String(40), nullable=True)
    chassis_number: Mapped[str | None] = mapped_column(String(40), nullable=True)
    colour: Mapped[str | None] = mapped_column(String(40), nullable=True)
    checklist: Mapped[dict[str, bool]] = mapped_column(
        JSON, default=dict, server_default=text("'{}'"), nullable=False
    )
    fuel_type: Mapped[str | None] = mapped_column(String(24), nullable=True)
    weekly_rent_amount: Mapped[Decimal | None] = mapped_column(Numeric(10, 2), nullable=True)
    photo_data: Mapped[str | None] = mapped_column(Text, nullable=True)
    notes: Mapped[str | None] = mapped_column(String(1000), nullable=True)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now()
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), onupdate=func.now()
    )
