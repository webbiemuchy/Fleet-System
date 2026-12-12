from datetime import date
from decimal import Decimal

from sqlalchemy import Date, ForeignKey, Index, Integer, Numeric, String, text
from sqlalchemy.orm import Mapped, mapped_column
from app.core.tenant import TenantMixin

from app.core.database import Base


class DriverAgreement(TenantMixin, Base):
    __tablename__ = "driver_agreements"
    __table_args__ = (Index(
        "uq_driver_agreements_current", "driver_id", unique=True,
        postgresql_where=text("end_date IS NULL AND driver_id IS NOT NULL"),
        sqlite_where=text("end_date IS NULL AND driver_id IS NOT NULL"),
    ),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    driver_id: Mapped[int | None] = mapped_column(
        ForeignKey("drivers.id", ondelete="SET NULL"), nullable=True, index=True
    )
    driver_name_snapshot: Mapped[str] = mapped_column(String(120), nullable=False)
    payment_amount: Mapped[Decimal] = mapped_column(Numeric(10, 2), nullable=False)
    payment_frequency: Mapped[str] = mapped_column(String(10), nullable=False)
    effective_date: Mapped[date] = mapped_column(Date, nullable=False)
    end_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    scheduled_end_date: Mapped[date | None] = mapped_column(Date, nullable=True)
