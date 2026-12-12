from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import CheckConstraint, Date, DateTime, ForeignKey, Integer, Numeric, String, Text, func
from sqlalchemy.orm import Mapped, mapped_column, relationship
from app.core.tenant import TenantMixin

from app.core.database import Base


class Expense(TenantMixin, Base):
    __tablename__ = "expenses"
    __table_args__ = (
        CheckConstraint("amount > 0", name="ck_expenses_amount_positive"),
        CheckConstraint("responsible_party IN ('owner', 'driver')", name="ck_expenses_responsible_party"),
        CheckConstraint("payment_status IN ('paid', 'unpaid')", name="ck_expenses_payment_status"),
        CheckConstraint("responsible_party != 'driver' OR driver_id IS NOT NULL OR driver_name_snapshot IS NOT NULL", name="ck_driver_expense_driver_required"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    description: Mapped[str] = mapped_column(String(160), nullable=False)
    category: Mapped[str] = mapped_column(String(40), nullable=False)
    amount: Mapped[Decimal] = mapped_column(Numeric(10, 2), nullable=False)
    expense_date: Mapped[date] = mapped_column(Date, nullable=False, index=True)
    vehicle_id: Mapped[int | None] = mapped_column(
        ForeignKey("vehicles.id", ondelete="SET NULL"), nullable=True, index=True
    )
    driver_id: Mapped[int | None] = mapped_column(
        ForeignKey("drivers.id", ondelete="SET NULL"), nullable=True, index=True
    )
    maintenance_id: Mapped[int | None] = mapped_column(Integer, nullable=True, unique=True)
    responsible_party: Mapped[str] = mapped_column(String(10), nullable=False)
    payment_status: Mapped[str] = mapped_column(String(12), default="paid", server_default="paid")
    note: Mapped[str | None] = mapped_column(Text, nullable=True)
    receipt_reference: Mapped[str | None] = mapped_column(String(120), nullable=True)
    vehicle_registration_snapshot: Mapped[str] = mapped_column(String(32), default="Deleted vehicle")
    driver_name_snapshot: Mapped[str | None] = mapped_column(String(120), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())

    vehicle = relationship("Vehicle")
    driver = relationship("Driver")
