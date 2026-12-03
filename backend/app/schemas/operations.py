from datetime import date, datetime
from decimal import Decimal
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, StringConstraints, model_validator

ShortText = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=200)]
ExpenseCategory = Literal["fuel", "fine", "maintenance", "licensing", "insurance", "repairs", "tolls", "other"]


class ExpenseCreate(BaseModel):
    description: ShortText
    category: ExpenseCategory
    amount: Decimal = Field(gt=0, max_digits=10, decimal_places=2)
    expense_date: date
    vehicle_id: int = Field(gt=0)
    driver_id: int | None = Field(default=None, gt=0)
    responsible_party: Literal["owner", "driver"]
    payment_status: Literal["paid", "unpaid"] = "paid"
    note: Annotated[str, StringConstraints(max_length=1000)] | None = None
    receipt_reference: Annotated[str, StringConstraints(max_length=120)] | None = None

    @model_validator(mode="after")
    def driver_required_for_driver_cost(self):
        if self.responsible_party == "driver" and self.driver_id is None:
            raise ValueError("A driver must be selected for a driver-responsible expense.")
        return self


class ExpenseUpdate(BaseModel):
    description: ShortText | None = None
    category: ExpenseCategory | None = None
    amount: Decimal | None = Field(default=None, gt=0, max_digits=10, decimal_places=2)
    expense_date: date | None = None
    driver_id: int | None = Field(default=None, gt=0)
    responsible_party: Literal["owner", "driver"] | None = None
    payment_status: Literal["paid", "unpaid"] | None = None
    note: Annotated[str, StringConstraints(max_length=1000)] | None = None
    receipt_reference: Annotated[str, StringConstraints(max_length=120)] | None = None


class ExpenseRead(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    description: str
    category: str
    amount: Decimal
    expense_date: date
    vehicle_id: int | None
    vehicle_registration: str
    driver_id: int | None
    driver_name: str | None
    responsible_party: str
    payment_status: str
    note: str | None
    receipt_reference: str | None
    maintenance_id: int | None = None


class MaintenanceCreate(BaseModel):
    vehicle_id: int = Field(gt=0)
    category: ShortText
    description: ShortText
    service_date: date | None = None
    current_mileage_km: int | None = Field(default=None, ge=0)
    next_service_mileage_km: int | None = Field(default=None, ge=0)
    next_service_date: date | None = None
    estimated_cost: Decimal | None = Field(default=None, gt=0, max_digits=10, decimal_places=2)
    actual_cost: Decimal | None = Field(default=None, gt=0, max_digits=10, decimal_places=2)
    status: Literal["scheduled", "in_progress", "completed", "cancelled"] = "scheduled"
    notes: Annotated[str, StringConstraints(max_length=2000)] | None = None


class MaintenanceUpdate(BaseModel):
    category: ShortText | None = None
    description: ShortText | None = None
    service_date: date | None = None
    current_mileage_km: int | None = Field(default=None, ge=0)
    next_service_mileage_km: int | None = Field(default=None, ge=0)
    next_service_date: date | None = None
    estimated_cost: Decimal | None = Field(default=None, gt=0, max_digits=10, decimal_places=2)
    actual_cost: Decimal | None = Field(default=None, gt=0, max_digits=10, decimal_places=2)
    status: Literal["scheduled", "in_progress", "completed", "cancelled"] | None = None
    notes: Annotated[str, StringConstraints(max_length=2000)] | None = None


class MaintenanceRead(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    vehicle_id: int | None
    vehicle_registration: str
    category: str
    description: str
    service_date: date | None
    current_mileage_km: int | None
    next_service_mileage_km: int | None
    next_service_date: date | None
    estimated_cost: Decimal | None
    actual_cost: Decimal | None
    status: str
    notes: str | None


class DocumentCreate(BaseModel):
    vehicle_id: int = Field(gt=0)
    name: ShortText
    document_number: Annotated[str, StringConstraints(max_length=80)] | None = None
    issue_date: date | None = None
    expiry_date: date | None = None
    file_reference: Annotated[str, StringConstraints(max_length=200)] | None = None


class DocumentRead(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    vehicle_id: int | None
    vehicle_registration: str
    name: str
    document_number: str | None
    issue_date: date | None
    expiry_date: date | None
    file_reference: str | None


class ReminderCreate(BaseModel):
    category: Literal["custom"] = "custom"
    title: ShortText
    description: Annotated[str, StringConstraints(max_length=1000)] = ""
    due_date: date | None = None
    due_mileage_km: int | None = Field(default=None, ge=0)
    priority: Literal["low", "normal", "high"] = "normal"
    vehicle_id: int | None = Field(default=None, gt=0)
    driver_id: int | None = Field(default=None, gt=0)

    @model_validator(mode="after")
    def requires_due_date_or_mileage(self):
        if self.due_date is None and self.due_mileage_km is None:
            raise ValueError("Set a due date, a due mileage, or both.")
        return self


class ReminderUpdate(BaseModel):
    status: Literal["upcoming", "due", "overdue", "completed", "dismissed"] | None = None
    is_read: bool | None = None


class ReminderBulkCleanup(BaseModel):
    ids: list[int] = Field(min_length=1, max_length=500)


class ReminderRead(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    category: str
    title: str
    description: str
    due_date: date | None
    due_mileage_km: int | None
    priority: str
    status: str
    is_read: bool
    vehicle_id: int | None
    driver_id: int | None
    vehicle_registration: str | None = None
    driver_name: str | None = None
    maintenance_id: int | None
    document_id: int | None
    obligation_id: int | None

