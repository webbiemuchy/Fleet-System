from datetime import date
from decimal import Decimal

from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from sqlalchemy import or_, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, selectinload

from app.core.database import get_db
from app.models.driver import Driver
from app.models.vehicle import Vehicle
from app.models.driver_assignment import DriverAssignment
from app.models.expense import Expense
from app.models.maintenance import MaintenanceRecord
from app.models.payment_obligation import PaymentObligation
from app.models.reminder import Reminder
from app.models.vehicle_document import VehicleDocument
from app.schemas.vehicle import VehicleCreate, VehicleRead, VehicleStatus, VehicleUpdate

router = APIRouter(prefix="/vehicles", tags=["vehicles"])


def _commit_vehicle(db: Session) -> None:
    try:
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="A vehicle with that registration already exists.",
        ) from exc


@router.get("", response_model=list[VehicleRead])
def list_vehicles(
    search: str | None = Query(default=None, max_length=100),
    vehicle_status: VehicleStatus | None = Query(default=None, alias="status"),
    limit: int = Query(default=500, ge=1, le=500),
    offset: int = Query(default=0, ge=0),
    include_inactive: bool = False,
    available_only: bool = False,
    db: Session = Depends(get_db),
) -> list[Vehicle]:
    statement = select(Vehicle)
    if not include_inactive and vehicle_status is None:
        statement = statement.where(Vehicle.status != "inactive")
    if available_only:
        statement = statement.where(Vehicle.status == "active").where(
            ~select(DriverAssignment.id).where(
                DriverAssignment.vehicle_id == Vehicle.id,
                DriverAssignment.end_date.is_(None),
            ).exists()
        )
    if vehicle_status is not None:
        statement = statement.where(Vehicle.status == vehicle_status)
    if search and search.strip():
        pattern = f"%{search.strip()}%"
        statement = statement.where(
            or_(
                Vehicle.registration.ilike(pattern),
                Vehicle.make.ilike(pattern),
                Vehicle.model.ilike(pattern),
                Vehicle.vin.ilike(pattern),
                Vehicle.chassis_number.ilike(pattern),
            )
        )
    statement = statement.order_by(Vehicle.registration).offset(offset).limit(limit)
    return list(db.scalars(statement))


@router.post("", response_model=VehicleRead, status_code=status.HTTP_201_CREATED)
def create_vehicle(payload: VehicleCreate, db: Session = Depends(get_db)) -> Vehicle:
    vehicle = Vehicle(**payload.model_dump())
    db.add(vehicle)
    _commit_vehicle(db)
    db.refresh(vehicle)
    return vehicle


@router.get("/{vehicle_id}", response_model=VehicleRead)
def get_vehicle(vehicle_id: int, db: Session = Depends(get_db)) -> Vehicle:
    vehicle = db.get(Vehicle, vehicle_id)
    if vehicle is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Vehicle not found.")
    return vehicle


@router.patch("/{vehicle_id}", response_model=VehicleRead)
def update_vehicle(
    vehicle_id: int,
    payload: VehicleUpdate,
    db: Session = Depends(get_db),
) -> Vehicle:
    vehicle = db.get(Vehicle, vehicle_id)
    if vehicle is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Vehicle not found.")
    for field, value in payload.model_dump(exclude_unset=True).items():
        setattr(vehicle, field, value)
    _commit_vehicle(db)
    db.refresh(vehicle)
    return vehicle


@router.delete("/{vehicle_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_vehicle(vehicle_id: int, db: Session = Depends(get_db)) -> Response:
    vehicle = db.get(Vehicle, vehicle_id)
    if vehicle is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Vehicle not found.")
    for assignment in db.scalars(select(DriverAssignment).where(DriverAssignment.vehicle_id == vehicle.id)).all():
        assignment.vehicle_registration_snapshot = vehicle.registration
        if assignment.end_date is None:
            assignment.end_date = date.today()
        if assignment.driver_id is not None:
            driver = db.get(Driver, assignment.driver_id)
            assignment.driver_name_snapshot = driver.name if driver else assignment.driver_name_snapshot
            if driver is not None and driver.vehicle_id == vehicle.id:
                driver.vehicle_id = None
    obligations = db.scalars(
        select(PaymentObligation)
        .options(selectinload(PaymentObligation.payments))
        .where(PaymentObligation.vehicle_id == vehicle.id)
    ).all()
    for obligation in obligations:
        obligation.vehicle_registration_snapshot = vehicle.registration
        received = sum(
            (payment.amount_received for payment in obligation.payments), Decimal("0.00")
        )
        if received < obligation.expected_amount:
            obligation.is_excluded_from_projection = True
    for expense in db.scalars(select(Expense).where(Expense.vehicle_id == vehicle.id)).all():
        expense.vehicle_registration_snapshot = vehicle.registration
    for record in db.scalars(select(MaintenanceRecord).where(MaintenanceRecord.vehicle_id == vehicle.id)).all():
        record.vehicle_registration_snapshot = vehicle.registration
    for document in db.scalars(select(VehicleDocument).where(VehicleDocument.vehicle_id == vehicle.id)).all():
        document.vehicle_registration_snapshot = vehicle.registration
    for reminder in db.scalars(select(Reminder).where(Reminder.vehicle_id == vehicle.id)).all():
        reminder.vehicle_registration_snapshot = vehicle.registration
        reminder.status = "dismissed"
        reminder.is_read = True
    db.delete(vehicle)
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)

