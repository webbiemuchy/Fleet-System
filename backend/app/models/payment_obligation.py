from datetime import date
from decimal import Decimal

from sqlalchemy import (
    CheckConstraint,
    Boolean,
    Date,
    ForeignKey,
    Integer,
    Numeric,
    String,
    text,
    UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship
from app.core.tenant import TenantMixin

from app.core.database import Base


class PaymentObligation(TenantMixin, Base):
    __tablename__ = "payment_obligations"
    __table_args__ = (
        CheckConstraint(
            "expected_amount > 0", name="ck_payment_obligations_amount_positive"
        ),
        UniqueConstraint("driver_id", "due_date", name="uq_obligation_driver_due_date"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    driver_id: Mapped[int | None] = mapped_column(
        ForeignKey("drivers.id", ondelete="SET NULL"), nullable=True, index=True
    )
    vehicle_id: Mapped[int | None] = mapped_column(
        ForeignKey("vehicles.id", ondelete="SET NULL"), nullable=True, index=True
    )
    due_date: Mapped[date] = mapped_column(Date)
    expected_amount: Mapped[Decimal] = mapped_column(Numeric(10, 2))
    driver_name_snapshot: Mapped[str] = mapped_column(String(120), default="Deleted driver")
    vehicle_registration_snapshot: Mapped[str | None] = mapped_column(String(32), nullable=True)
    agreement_id: Mapped[int | None] = mapped_column(
        ForeignKey("driver_agreements.id", ondelete="SET NULL"), nullable=True
    )
    is_excluded_from_projection: Mapped[bool] = mapped_column(
        Boolean, default=False, server_default=text("false"), nullable=False
    )

    driver = relationship("Driver", back_populates="obligations")
    payments = relationship(
        "Payment", back_populates="obligation", order_by="Payment.payment_date"
    )
