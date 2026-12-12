from datetime import date, timedelta

from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.v1.drivers import generate_obligations
from app.core.database import get_db
from app.models.driver import Driver
from app.models.maintenance import MaintenanceRecord
from app.models.payment_obligation import PaymentObligation
from app.models.reminder import Reminder
from app.models.vehicle import Vehicle
from app.models.vehicle_document import VehicleDocument
from app.schemas.operations import ReminderBulkCleanup, ReminderCreate, ReminderRead, ReminderUpdate

router = APIRouter(prefix="/reminders", tags=["reminders"])


def _upsert_related_reminder(db: Session, *, category: str, title: str, description: str,
                             due_date: date | None, due_mileage_km: int | None,
                             vehicle_id: int | None = None, driver_id: int | None = None,
                             obligation_id: int | None = None, maintenance_id: int | None = None,
                             document_id: int | None = None, priority: str = "normal") -> None:
    criterion = (
        Reminder.obligation_id == obligation_id if obligation_id is not None else
        Reminder.maintenance_id == maintenance_id if maintenance_id is not None else
        Reminder.document_id == document_id if document_id is not None else
        (Reminder.driver_id == driver_id) & (Reminder.category == category) if driver_id is not None else
        (Reminder.vehicle_id == vehicle_id) & (Reminder.category == category)
    )
    reminder = db.scalar(select(Reminder).where(criterion))
    if reminder is None:
        db.add(Reminder(
            category=category, title=title, description=description,
            due_date=due_date, due_mileage_km=due_mileage_km,
            vehicle_id=vehicle_id, driver_id=driver_id,
            obligation_id=obligation_id, maintenance_id=maintenance_id,
            document_id=document_id, priority=priority,
        ))
        # Flush so the status recalculation below can see reminders even in
        # sessions configured with autoflush disabled.
        db.flush()
    else:
        reminder.title = title
        reminder.description = description
        reminder.due_date = due_date
        reminder.due_mileage_km = due_mileage_km
        reminder.vehicle_id = vehicle_id
        reminder.driver_id = driver_id
        reminder.priority = priority


def _sync_reminders(db: Session) -> None:
    today = date.today()
    active_drivers = db.scalars(select(Driver).where(Driver.is_active.is_(True))).all()
    through = today + timedelta(days=30)
    for driver in active_drivers:
        generate_obligations(db, driver, through=through)
        if driver.license_expiry is None:
            related = db.scalars(select(Reminder).where(Reminder.driver_id == driver.id, Reminder.category == "licence")).all()
            for item in related:
                item.status = "dismissed"
                item.is_read = True
        else:
            due_date = driver.license_expiry - timedelta(days=30)
            _upsert_related_reminder(
                db,
                category="licence",
                title="Driver licence expiry",
                description=f"{driver.name} · {driver.identification_number or 'licence'} expires {driver.license_expiry.isoformat()}.",
                due_date=due_date,
                due_mileage_km=None,
                vehicle_id=driver.vehicle_id,
                driver_id=driver.id,
                priority="high" if due_date <= today + timedelta(days=14) else "normal",
            )
    obligations = db.scalars(
        select(PaymentObligation).join(Driver).where(
            PaymentObligation.due_date <= through,
            Driver.is_active.is_(True),
        )
    ).all()
    for obligation in obligations:
        received = sum((item.amount_received for item in obligation.payments), start=0)
        if received < obligation.expected_amount:
            _upsert_related_reminder(
                db, category="payment", title="Payment due",
                description=f"{obligation.driver.name} has a payment due.",
                due_date=obligation.due_date, due_mileage_km=None,
                vehicle_id=obligation.vehicle_id, driver_id=obligation.driver_id,
                obligation_id=obligation.id,
                priority="high" if obligation.due_date < today else "normal",
            )
        else:
            reminder = db.scalar(select(Reminder).where(Reminder.obligation_id == obligation.id))
            if reminder is not None and reminder.status not in ("completed", "dismissed"):
                reminder.status = "completed"

    for record in db.scalars(select(MaintenanceRecord).where(MaintenanceRecord.status.in_(["scheduled", "in_progress"]))).all():
        if record.vehicle_id is None:
            reminder = db.scalar(select(Reminder).where(Reminder.maintenance_id == record.id))
            if reminder is not None:
                reminder.status = "dismissed"
                reminder.is_read = True
            continue
        if record.next_service_date is not None or record.next_service_mileage_km is not None:
            _upsert_related_reminder(
                db, category="maintenance", title=record.description,
                description=f"{record.vehicle.registration}: {record.category} service.",
                due_date=record.next_service_date,
                due_mileage_km=record.next_service_mileage_km,
                vehicle_id=record.vehicle_id, maintenance_id=record.id,
            )

    for document in db.scalars(select(VehicleDocument).where(VehicleDocument.expiry_date.is_not(None))).all():
        if document.vehicle_id is None:
            reminder = db.scalar(select(Reminder).where(Reminder.document_id == document.id))
            if reminder is not None:
                reminder.status = "dismissed"
                reminder.is_read = True
            continue
        due_date = document.expiry_date - timedelta(days=30)
        _upsert_related_reminder(
            db, category="document", title=f"{document.name} expiry",
            description=f"{document.name} for {document.vehicle.registration} expires {document.expiry_date.isoformat()}.",
            due_date=due_date, due_mileage_km=None,
            vehicle_id=document.vehicle_id, document_id=document.id,
            priority="high" if due_date <= today else "normal",
        )

    for vehicle in db.scalars(select(Vehicle)).all():
        if vehicle.insurance_expiry is None:
            related = db.scalars(select(Reminder).where(Reminder.vehicle_id == vehicle.id, Reminder.category == "insurance")).all()
            for item in related:
                item.status = "dismissed"
                item.is_read = True
        else:
            due_date = vehicle.insurance_expiry - timedelta(days=30)
            _upsert_related_reminder(
                db,
                category="insurance",
                title="Vehicle insurance renewal",
                description=f"{vehicle.registration} insurance expires {vehicle.insurance_expiry.isoformat()}.",
                due_date=due_date,
                due_mileage_km=None,
                vehicle_id=vehicle.id,
                priority="normal",
            )

    reminders = db.scalars(select(Reminder)).all()
    for reminder in reminders:
        if reminder.status in ("completed", "dismissed"):
            continue
        mileage_due = (
            reminder.due_mileage_km is not None
            and reminder.vehicle is not None
            and reminder.vehicle.odometer_km is not None
            and reminder.vehicle.odometer_km >= reminder.due_mileage_km
        )
        date_due = reminder.due_date is not None and reminder.due_date <= today
        if mileage_due or date_due:
            reminder.status = "overdue" if (
                mileage_due or (reminder.due_date is not None and reminder.due_date < today)
            ) else "due"
        else:
            reminder.status = "upcoming"
    db.flush()


def _read(item: Reminder) -> ReminderRead:
    return ReminderRead(
        id=item.id, category=item.category, title=item.title,
        description=item.description, due_date=item.due_date,
        due_mileage_km=item.due_mileage_km,
        priority=item.priority, status=item.status, is_read=item.is_read,
        vehicle_id=item.vehicle_id, driver_id=item.driver_id,
        vehicle_registration=item.vehicle.registration if item.vehicle else item.vehicle_registration_snapshot,
        driver_name=item.driver.name if item.driver else item.driver_name_snapshot,
        maintenance_id=item.maintenance_id, document_id=item.document_id,
        obligation_id=item.obligation_id,
    )


@router.get("", response_model=list[ReminderRead])
def list_reminders(
    status_filter: str | None = Query(default=None, alias="status"),
    unread_only: bool = False,
    db: Session = Depends(get_db),
) -> list[ReminderRead]:
    _sync_reminders(db)
    statement = select(Reminder)
    if status_filter:
        statement = statement.where(Reminder.status == status_filter)
    if unread_only:
        statement = statement.where(Reminder.is_read.is_(False))
    items = db.scalars(statement.order_by(Reminder.due_date, Reminder.id)).all()
    db.commit()
    return [_read(item) for item in items]


@router.post("", response_model=ReminderRead, status_code=status.HTTP_201_CREATED)
def create_reminder(payload: ReminderCreate, db: Session = Depends(get_db)) -> ReminderRead:
    if payload.vehicle_id and db.get(Vehicle, payload.vehicle_id) is None:
        raise HTTPException(status_code=404, detail="Vehicle not found.")
    if payload.driver_id and db.get(Driver, payload.driver_id) is None:
        raise HTTPException(status_code=404, detail="Driver not found.")
    item = Reminder(**payload.model_dump())
    db.add(item)
    db.commit()
    db.refresh(item)
    return _read(item)


@router.patch("/{reminder_id}", response_model=ReminderRead)
def update_reminder(reminder_id: int, payload: ReminderUpdate, db: Session = Depends(get_db)) -> ReminderRead:
    item = db.get(Reminder, reminder_id)
    if item is None:
        raise HTTPException(status_code=404, detail="Reminder not found.")
    for key, value in payload.model_dump(exclude_unset=True).items():
        setattr(item, key, value)
    db.commit()
    db.refresh(item)
    return _read(item)


@router.post("/{reminder_id}/complete", response_model=ReminderRead)
def complete_reminder(reminder_id: int, db: Session = Depends(get_db)) -> ReminderRead:
    item = db.get(Reminder, reminder_id)
    if item is None:
        raise HTTPException(status_code=404, detail="Reminder not found.")
    item.status = "completed"
    item.is_read = True
    db.commit()
    db.refresh(item)
    return _read(item)


@router.post("/bulk-cleanup")
def bulk_cleanup(payload: ReminderBulkCleanup, db: Session = Depends(get_db)) -> dict:
    ids = set(payload.ids)
    items = db.scalars(select(Reminder).where(Reminder.id.in_(ids))).all()
    if len(items) != len(ids):
        raise HTTPException(status_code=404, detail="One or more selected reminders no longer exist.")
    deleted, dismissed = [], []
    for item in items:
        if item.category == "custom":
            deleted.append(item.id)
            db.delete(item)
        else:
            item.status = "dismissed"
            item.is_read = True
            dismissed.append(item.id)
    db.commit()
    return {"deleted_ids": deleted, "dismissed_ids": dismissed}
