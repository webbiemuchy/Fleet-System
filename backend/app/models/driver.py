from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import (
    Boolean,
    CheckConstraint,
    Date,
    DateTime,
    ForeignKey,
    Integer,
    Numeric,
    String,
    func,
    text,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.core.database import Base


class Driver(Base):
    __tablename__ = "drivers"
    __table_args__ = (
        CheckConstraint(
            "payment_amount > 0", name="ck_drivers_payment_amount_positive"
        ),
        CheckConstraint(
            "payment_frequency IN ('weekly', 'monthly')",
            name="ck_drivers_payment_frequency",
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    name: Mapped[str] = mapped_column(String(120))
    phone: Mapped[str | None] = mapped_column(String(40), nullable=True)
    identification_number: Mapped[str | None] = mapped_column(String(40), nullable=True)
    vehicle_id: Mapped[int | None] = mapped_column(
        ForeignKey("vehicles.id", ondelete="SET NULL"), nullable=True
    )
    payment_amount: Mapped[Decimal] = mapped_column(Numeric(10, 2))
    payment_frequency: Mapped[str] = mapped_column(String(10))
    first_due_date: Mapped[date] = mapped_column(Date)
    agreement_end_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    is_active: Mapped[bool] = mapped_column(
        Boolean, default=True, server_default=text("true")
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now()
    )

    vehicle = relationship("Vehicle")
    obligations = relationship("PaymentObligation", back_populates="driver")
