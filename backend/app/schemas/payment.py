from datetime import date, datetime
from decimal import Decimal
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, StringConstraints

PaymentNote = Annotated[str, StringConstraints(strip_whitespace=True, max_length=500)]
PaymentStatus = Literal["upcoming", "due", "partially_paid", "overdue", "paid"]
PaymentMethod = Literal["cash", "bank_transfer", "card", "other"]


class PaymentCreate(BaseModel):
    obligation_id: int = Field(gt=0)
    amount_received: Decimal = Field(gt=0, max_digits=10, decimal_places=2)
    payment_date: date
    note: PaymentNote | None = None
    method: PaymentMethod = "other"
    idempotency_key: Annotated[str, StringConstraints(strip_whitespace=True, min_length=8, max_length=64)] | None = None


class PaymentRead(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    amount_received: Decimal
    payment_date: date
    note: str | None
    confirmed_at: datetime
    method: PaymentMethod = "other"
    receipt_reference: str | None = None
    idempotency_key: str | None = None


class PaymentObligationRead(BaseModel):
    id: int
    driver_id: int | None
    driver_name: str
    vehicle_registration: str | None
    due_date: date
    expected_amount: Decimal
    amount_received: Decimal
    outstanding_amount: Decimal
    status: PaymentStatus
    payments: list[PaymentRead]
    vehicle_id: int | None = None
    is_excluded_from_projection: bool = False
