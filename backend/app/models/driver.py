from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import (
    Boolean,
    CheckConstraint,
    Date,
    DateTime,
    Date,
    ForeignKey,
    Integer,
    Numeric,
    String,
    Text,
    func,
    text,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.core.database import Base
from app.core.tenant import TenantMixin


class Driver(TenantMixin, Base):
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
    photo_data: Mapped[str | None] = mapped_column(Text, nullable=True)
    qualifications: Mapped[str | None] = mapped_column(String(1000), nullable=True)
    next_of_kin_name: Mapped[str | None] = mapped_column(String(120), nullable=True)
    next_of_kin_phone: Mapped[str | None] = mapped_column(String(40), nullable=True)
    next_of_kin_id_number: Mapped[str | None] = mapped_column(String(40), nullable=True)
    id_document_data: Mapped[str | None] = mapped_column(Text, nullable=True)
    license_document_data: Mapped[str | None] = mapped_column(Text, nullable=True)
    license_expiry: Mapped[date | None] = mapped_column(Date, nullable=True)
    duty_status: Mapped[str] = mapped_column(String(16), default="on_duty", server_default=text("'on_duty'"))
    joined_date: Mapped[date | None] = mapped_column(Date, nullable=True)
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
