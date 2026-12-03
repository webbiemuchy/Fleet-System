from datetime import date, timedelta

from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.database import get_db
from app.models.expense import Expense
from app.models.maintenance import MaintenanceRecord
from app.models.reminder import Reminder
from app.models.vehicle import Vehicle
from app.schemas.operations import MaintenanceCreate, MaintenanceRead, MaintenanceUpdate

router = APIRouter(prefix="/maintenance", tags=["maintenance"])


def _read(record: MaintenanceRecord) -> MaintenanceRead:
    return MaintenanceRead(
        id=record.id,
        vehicle_id=record.vehicle_id,
        vehicle_registration=record.vehicle.registration if record.vehicle else record.vehicle_registration_snapshot,
        category=record.category,
        description=record.description,
        service_date=record.service_date,
        current_mileage_km=record.current_mileage_km,
        next_service_mileage_km=record.next_service_mileage_km,
        next_service_date=record.next_service_date,
        estimated_cost=record.estimated_cost,
        actual_cost=record.actual_cost,
        status=record.status,
        notes=record.notes,
    )


def _sync_reminder(db: Session, record: MaintenanceRecord) -> None:
    reminder = db.scalar(select(Reminder).where(Reminder.maintenance_id == record.id))
    if record.vehicle_id is None or record.status in ("completed", "cancelled") or (
        record.next_service_date is None and record.next_service_mileage_km is None
    ):
        if reminder is not None:
            db.delete(reminder)
        return
    if reminder is None:
        reminder = Reminder(
            category="maintenance",
            title=f"{record.category.title()} service",
            description=record.description,
            due_date=record.next_service_date,
            due_mileage_km=record.next_service_mileage_km,
            priority="normal",
            vehicle_id=record.vehicle_id,
            maintenance_id=record.id,
        )
        db.add(reminder)
    else:
        reminder.due_date = record.next_service_date
        reminder.due_mileage_km = record.next_service_mileage_km
        reminder.vehicle_id = record.vehicle_id


def _sync_completed_expense(db: Session, record: MaintenanceRecord) -> None:
    expense = db.scalar(select(Expense).where(Expense.maintenance_id == record.id))
    if record.vehicle_id is None:
        return
    if record.status != "completed" or record.actual_cost is None or record.service_date is None:
        if expense is not None:
            db.delete(expense)
        return
    if expense is None:
        expense = Expense(
            maintenance_id=record.id,
            vehicle_id=record.vehicle_id,
            description=record.description,
            category="maintenance",
            amount=record.actual_cost,
            expense_date=record.service_date,
            responsible_party="owner",
            payment_status="paid",
            note=record.notes,
        )
        db.add(expense)
    else:
        expense.amount = record.actual_cost
        expense.expense_date = record.service_date
        expense.vehicle_id = record.vehicle_id
        expense.description = record.description
        expense.note = record.notes


@router.get("", response_model=list[MaintenanceRead])
def list_maintenance(
    vehicle_id: int | None = Query(default=None, gt=0),
    status_filter: str | None = Query(default=None, alias="status"),
    db: Session = Depends(get_db),
) -> list[MaintenanceRead]:
    statement = select(MaintenanceRecord)
    if vehicle_id is not None:
        statement = statement.where(MaintenanceRecord.vehicle_id == vehicle_id)
    if status_filter:
        statement = statement.where(MaintenanceRecord.status == status_filter)
    records = db.scalars(statement.order_by(MaintenanceRecord.next_service_date, MaintenanceRecord.id)).all()
    for record in records:
        _sync_reminder(db, record)
    db.commit()
    return [_read(record) for record in records]


@router.post("", response_model=MaintenanceRead, status_code=status.HTTP_201_CREATED)
def create_maintenance(payload: MaintenanceCreate, db: Session = Depends(get_db)) -> MaintenanceRead:
    vehicle = db.get(Vehicle, payload.vehicle_id)
    if vehicle is None:
        raise HTTPException(status_code=404, detail="Vehicle not found.")
    record = MaintenanceRecord(**payload.model_dump())
    db.add(record)
    db.flush()
    if payload.current_mileage_km is not None and (
        vehicle.odometer_km is None or payload.current_mileage_km > vehicle.odometer_km
    ):
        vehicle.odometer_km = payload.current_mileage_km
    _sync_reminder(db, record)
    _sync_completed_expense(db, record)
    db.commit()
    db.refresh(record)
    return _read(record)


@router.patch("/{record_id}", response_model=MaintenanceRead)
def update_maintenance(record_id: int, payload: MaintenanceUpdate, db: Session = Depends(get_db)) -> MaintenanceRead:
    record = db.get(MaintenanceRecord, record_id)
    if record is None:
        raise HTTPException(status_code=404, detail="Maintenance record not found.")
    changes = payload.model_dump(exclude_unset=True)
    if record.vehicle_id is None and changes.get("status") == "completed":
        raise HTTPException(status_code=409, detail="Maintenance for a deleted vehicle is historical and cannot be completed.")
    for field, value in changes.items():
        setattr(record, field, value)
    vehicle = db.get(Vehicle, record.vehicle_id)
    if vehicle is not None and record.current_mileage_km is not None and (
        vehicle.odometer_km is None or record.current_mileage_km > vehicle.odometer_km
    ):
        vehicle.odometer_km = record.current_mileage_km
    _sync_reminder(db, record)
    _sync_completed_expense(db, record)
    db.commit()
    db.refresh(record)
    return _read(record)


@router.post("/{record_id}/complete", response_model=MaintenanceRead)
def complete_maintenance(record_id: int, db: Session = Depends(get_db)) -> MaintenanceRead:
    record = db.get(MaintenanceRecord, record_id)
    if record is None:
        raise HTTPException(status_code=404, detail="Maintenance record not found.")
    if record.vehicle_id is None:
        raise HTTPException(status_code=409, detail="Maintenance for a deleted vehicle is historical and cannot be completed.")
    record.status = "completed"
    record.service_date = record.service_date or date.today()
    _sync_reminder(db, record)
    _sync_completed_expense(db, record)
    db.commit()
    db.refresh(record)
    return _read(record)
