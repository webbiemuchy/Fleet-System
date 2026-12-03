from datetime import date
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, StringConstraints, field_validator, model_validator

VehicleRegistration = Annotated[
    str, StringConstraints(strip_whitespace=True, min_length=1, max_length=32)
]
VehicleName = Annotated[
    str, StringConstraints(strip_whitespace=True, min_length=1, max_length=80)
]
VehicleStatus = Literal["active", "maintenance", "inactive"]


class VehicleCreate(BaseModel):
    registration: VehicleRegistration
    make: VehicleName
    model: VehicleName
    year: int = Field(ge=1886, le=2100)
    status: VehicleStatus = "active"
    odometer_km: int | None = Field(default=None, ge=0)
    vehicle_type: Annotated[str, StringConstraints(strip_whitespace=True, max_length=60)] | None = None
    purchase_date: date | None = None
    license_expiry: date | None = None
    notes: Annotated[str, StringConstraints(max_length=1000)] | None = None

    @field_validator("registration")
    @classmethod
    def normalize_registration(cls, value: str) -> str:
        return value.upper()


class VehicleUpdate(BaseModel):
    registration: VehicleRegistration | None = None
    make: VehicleName | None = None
    model: VehicleName | None = None
    year: int | None = Field(default=None, ge=1886, le=2100)
    status: VehicleStatus | None = None
    odometer_km: int | None = Field(default=None, ge=0)
    vehicle_type: Annotated[str, StringConstraints(strip_whitespace=True, max_length=60)] | None = None
    purchase_date: date | None = None
    license_expiry: date | None = None
    notes: Annotated[str, StringConstraints(max_length=1000)] | None = None

    @field_validator("registration")
    @classmethod
    def normalize_registration(cls, value: str | None) -> str | None:
        return value.upper() if value is not None else None

    @field_validator("registration", "make", "model", "year", "status")
    @classmethod
    def required_values_cannot_be_null(cls, value: object) -> object:
        if value is None:
            raise ValueError("This field cannot be null.")
        return value

    @model_validator(mode="after")
    def require_at_least_one_field(self) -> "VehicleUpdate":
        if not self.model_fields_set:
            raise ValueError("At least one field must be provided.")
        return self


class VehicleRead(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    registration: str
    make: str
    model: str
    year: int
    status: VehicleStatus
    odometer_km: int | None
    vehicle_type: str | None = None
    purchase_date: date | None = None
    license_expiry: date | None = None
    notes: str | None = None
