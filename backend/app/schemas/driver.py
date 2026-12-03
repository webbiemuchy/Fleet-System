from datetime import date
from decimal import Decimal
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, StringConstraints, field_validator

DriverName = Annotated[
    str, StringConstraints(strip_whitespace=True, min_length=1, max_length=120)
]
DriverPhone = Annotated[str, StringConstraints(strip_whitespace=True, max_length=40)]
PaymentFrequency = Literal["weekly", "monthly"]


class DriverCreate(BaseModel):
    name: DriverName
    phone: DriverPhone | None = None
    vehicle_id: int = Field(gt=0)
    payment_amount: Decimal = Field(gt=0, max_digits=10, decimal_places=2)
    payment_frequency: PaymentFrequency
    first_due_date: date
    agreement_end_date: date | None = None
    identification_number: Annotated[str, StringConstraints(strip_whitespace=True, max_length=40)] | None = None

    @field_validator("phone")
    @classmethod
    def empty_phone_is_unset(cls, value: str | None) -> str | None:
        return value or None


class DriverUpdate(BaseModel):
    name: DriverName | None = None
    phone: DriverPhone | None = None
    identification_number: Annotated[str, StringConstraints(strip_whitespace=True, max_length=40)] | None = None


class AssignmentCreate(BaseModel):
    vehicle_id: int = Field(gt=0)
    start_date: date


class AgreementUpdate(BaseModel):
    payment_amount: Decimal = Field(gt=0, max_digits=10, decimal_places=2)
    payment_frequency: PaymentFrequency
    first_due_date: date
    agreement_end_date: date | None = None


class DriverAgreementCreate(BaseModel):
    payment_amount: Decimal = Field(gt=0, max_digits=10, decimal_places=2)
    payment_frequency: PaymentFrequency
    effective_date: date
    agreement_end_date: date | None = None


class DriverEdit(BaseModel):
    name: DriverName
    phone: DriverPhone | None = None
    identification_number: Annotated[str, StringConstraints(strip_whitespace=True, max_length=40)] | None = None
    vehicle_id: int = Field(gt=0)
    payment_amount: Decimal = Field(gt=0, max_digits=10, decimal_places=2)
    payment_frequency: PaymentFrequency
    effective_date: date
    agreement_end_date: date | None = None


class DriverRead(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str
    phone: str | None
    vehicle_id: int | None
    vehicle_registration: str | None
    payment_amount: Decimal
    payment_frequency: PaymentFrequency
    first_due_date: date
    is_active: bool
    identification_number: str | None = None
    agreement_end_date: date | None = None
