from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import (
    CheckConstraint,
    Date,
    DateTime,
    ForeignKey,
    Integer,
    Numeric,
    String,
    Text,
    func,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship
from app.core.tenant import TenantMixin

from app.core.database import Base


class Payment(TenantMixin, Base):
    __tablename__ = "payments"
    __table_args__ = (
        CheckConstraint("amount_received > 0", name="ck_payments_amount_positive"),
        CheckConstraint("method IN ('cash', 'bank_transfer', 'card', 'other')", name="ck_payments_method"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    obligation_id: Mapped[int] = mapped_column(
        ForeignKey("payment_obligations.id", ondelete="RESTRICT"), index=True
    )
    amount_received: Mapped[Decimal] = mapped_column(Numeric(10, 2))
    payment_date: Mapped[date] = mapped_column(Date)
    note: Mapped[str | None] = mapped_column(Text, nullable=True)
    method: Mapped[str] = mapped_column(String(24), default="other", server_default="other")
    idempotency_key: Mapped[str | None] = mapped_column(String(64), unique=True, nullable=True)
    receipt_reference: Mapped[str | None] = mapped_column(String(40), unique=True, nullable=True)
    confirmed_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now()
    )

    obligation = relationship("PaymentObligation", back_populates="payments")
