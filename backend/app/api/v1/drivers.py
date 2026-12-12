from datetime import date, timedelta
from calendar import monthrange
from decimal import Decimal

from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, selectinload

from app.core.database import get_db
from app.models.driver import Driver
from app.models.driver_assignment import DriverAssignment
from app.models.driver_agreement import DriverAgreement
from app.models.expense import Expense
from app.models.payment_obligation import PaymentObligation
from app.models.reminder import Reminder
from app.models.vehicle import Vehicle
from app.schemas.driver import AgreementUpdate, AssignmentCreate, DriverAgreementCreate, DriverCreate, DriverEdit, DriverRead, DriverUpdate

router = APIRouter(prefix="/drivers", tags=["drivers"])


def _due_after(current: date, frequency: str, anchor_day: int) -> date:
    if frequency == "weekly":
        return current + timedelta(days=7)
    month_index = current.year * 12 + current.month
    next_year, next_month_zero_based = divmod(month_index, 12)
    next_month = next_month_zero_based + 1
    return date(
        next_year,
        next_month,
        min(anchor_day, monthrange(next_year, next_month)[1]),
    )


def generate_obligations(
    db: Session, driver: Driver, *, through: date
) -> None:
    agreement = db.scalar(select(DriverAgreement).where(
        DriverAgreement.driver_id == driver.id, DriverAgreement.end_date.is_(None)
    ).order_by(DriverAgreement.effective_date.desc()))
    latest_due = db.scalar(
        select(func.max(PaymentObligation.due_date)).where(
            PaymentObligation.agreement_id == agreement.id if agreement else PaymentObligation.driver_id == driver.id
        )
    )
    current_due = (
        _due_after(latest_due, driver.payment_frequency, driver.first_due_date.day)
        if latest_due is not None
        else driver.first_due_date
    )
    generated = 0
    while current_due <= through and (
        driver.agreement_end_date is None or current_due <= driver.agreement_end_date
    ):
        already_scheduled = db.scalar(select(PaymentObligation.id).where(
            PaymentObligation.driver_id == driver.id,
            PaymentObligation.due_date == current_due,
        ))
        if already_scheduled is None:
            db.add(
                PaymentObligation(
                    driver_id=driver.id,
                    vehicle_id=driver.vehicle_id,
                    agreement_id=agreement.id if agreement else None,
                    due_date=current_due,
                    expected_amount=driver.payment_amount,
                    driver_name_snapshot=driver.name,
                    vehicle_registration_snapshot=(driver.vehicle.registration if driver.vehicle else None),
                )
            )
            generated += 1
        if generated > 2000:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail="The first due date is too far in the past to create this schedule.",
            )
        current_due = _due_after(
            current_due, driver.payment_frequency, driver.first_due_date.day
        )


def _driver_response(db: Session, driver: Driver) -> DriverRead:
    assignment = db.scalar(
        select(DriverAssignment).where(
            DriverAssignment.driver_id == driver.id,
            DriverAssignment.end_date.is_(None),
        )
    )
    vehicle_id = assignment.vehicle_id if assignment else driver.vehicle_id
    vehicle = db.get(Vehicle, vehicle_id) if vehicle_id else None
    return DriverRead(
        id=driver.id,
        name=driver.name,
        phone=driver.phone,
        vehicle_id=vehicle_id,
        vehicle_registration=vehicle.registration if vehicle else None,
        payment_amount=driver.payment_amount,
        payment_frequency=driver.payment_frequency,
        first_due_date=driver.first_due_date,
        is_active=driver.is_active,
        identification_number=driver.identification_number,
        agreement_end_date=driver.agreement_end_date,
        photo_data=driver.photo_data,
        qualifications=driver.qualifications,
        next_of_kin_name=driver.next_of_kin_name,
        next_of_kin_phone=driver.next_of_kin_phone,
        next_of_kin_id_number=driver.next_of_kin_id_number,
        id_document_data=driver.id_document_data,
        license_document_data=driver.license_document_data,
        license_expiry=driver.license_expiry,
        duty_status=driver.duty_status,
        joined_date=driver.joined_date,
    )


@router.get("", response_model=list[DriverRead])
def list_drivers(
    search: str | None = Query(default=None, max_length=100),
    db: Session = Depends(get_db),
) -> list[DriverRead]:
    statement = select(Driver).where(Driver.is_active.is_(True))
    if search and search.strip():
        statement = statement.where(Driver.name.ilike(f"%{search.strip()}%"))
    drivers = db.scalars(statement.order_by(Driver.name)).all()
    return [_driver_response(db, driver) for driver in drivers]


@router.post("", response_model=DriverRead, status_code=status.HTTP_201_CREATED)
def create_driver(payload: DriverCreate, db: Session = Depends(get_db)) -> DriverRead:
    vehicle = db.get(Vehicle, payload.vehicle_id)
    if vehicle is None:
        raise HTTPException(status_code=404, detail="Vehicle not found.")
    if vehicle.status != "active":
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT, detail="Choose an active vehicle that is not in maintenance."
        )
    occupied = db.scalar(select(DriverAssignment).where(
        DriverAssignment.vehicle_id == vehicle.id, DriverAssignment.end_date.is_(None)
    ))
    if occupied is not None:
        raise HTTPException(status_code=409, detail="This vehicle already has an active driver.")
    driver = Driver(**payload.model_dump())
    db.add(driver)
    try:
        db.flush()
        agreement = DriverAgreement(
            driver_id=driver.id, driver_name_snapshot=driver.name,
            payment_amount=driver.payment_amount,
            payment_frequency=driver.payment_frequency,
            effective_date=driver.first_due_date,
            scheduled_end_date=driver.agreement_end_date,
        )
        db.add(agreement)
        db.flush()
        db.add(DriverAssignment(
            driver_id=driver.id, vehicle_id=driver.vehicle_id,
            start_date=date.today(), driver_name_snapshot=driver.name,
            vehicle_registration_snapshot=vehicle.registration,
        ))
        generate_obligations(db, driver, through=date.today() + timedelta(days=30))
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Could not save this driver agreement.",
        ) from exc
    db.refresh(driver)
    return _driver_response(db, driver)


@router.delete("/{driver_id}", status_code=status.HTTP_204_NO_CONTENT)
def archive_driver(driver_id: int, db: Session = Depends(get_db)) -> None:
    driver = db.get(Driver, driver_id)
    if driver is None or not driver.is_active:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Driver not found.")
    obligations = db.scalars(
        select(PaymentObligation)
        .options(selectinload(PaymentObligation.payments))
        .where(PaymentObligation.driver_id == driver.id)
    ).all()
    for obligation in obligations:
        obligation.driver_name_snapshot = driver.name
        if obligation.vehicle_id:
            vehicle = db.get(Vehicle, obligation.vehicle_id)
            obligation.vehicle_registration_snapshot = vehicle.registration if vehicle else obligation.vehicle_registration_snapshot
        received = sum(
            (payment.amount_received for payment in obligation.payments), Decimal("0.00")
        )
        if received < obligation.expected_amount:
            obligation.is_excluded_from_projection = True
    for assignment in db.scalars(select(DriverAssignment).where(DriverAssignment.driver_id == driver.id)).all():
        assignment.driver_name_snapshot = driver.name
        if assignment.end_date is None:
            assignment.end_date = date.today()
        if assignment.vehicle_id:
            vehicle = db.get(Vehicle, assignment.vehicle_id)
            assignment.vehicle_registration_snapshot = vehicle.registration if vehicle else assignment.vehicle_registration_snapshot
    for expense in db.scalars(select(Expense).where(Expense.driver_id == driver.id)).all():
        expense.driver_name_snapshot = driver.name
    for agreement in db.scalars(select(DriverAgreement).where(DriverAgreement.driver_id == driver.id)).all():
        agreement.driver_name_snapshot = driver.name
        agreement.driver_id = None
    for reminder in db.scalars(select(Reminder).where(Reminder.driver_id == driver.id)).all():
        reminder.driver_name_snapshot = driver.name
        reminder.driver_id = None
        reminder.status = "dismissed"
        reminder.is_read = True
    obligation_ids = select(PaymentObligation.id).where(PaymentObligation.driver_id == driver.id)
    for reminder in db.scalars(select(Reminder).where(Reminder.obligation_id.in_(obligation_ids))).all():
        reminder.driver_name_snapshot = driver.name
        reminder.status = "dismissed"
        reminder.is_read = True
    db.delete(driver)
    db.commit()


@router.post("/{driver_id}/assignments", status_code=status.HTTP_201_CREATED)
def assign_driver(driver_id: int, payload: AssignmentCreate, db: Session = Depends(get_db)) -> dict:
    driver = db.get(Driver, driver_id)
    vehicle_id = payload.vehicle_id
    start_date = payload.start_date
    if driver is None or not driver.is_active:
        raise HTTPException(status_code=404, detail="Active driver not found.")
    vehicle = db.get(Vehicle, vehicle_id) if isinstance(vehicle_id, int) else None
    if vehicle is None or vehicle.status != "active":
        raise HTTPException(status_code=404, detail="Available vehicle not found.")
    existing = db.scalars(
        select(DriverAssignment).where(
            DriverAssignment.end_date.is_(None),
            (DriverAssignment.driver_id == driver.id) | (DriverAssignment.vehicle_id == vehicle.id),
        )
    ).all()
    for assignment in existing:
        if start_date < assignment.start_date:
            raise HTTPException(status_code=422, detail="New assignments must start after the current assignment began.")
        assignment.end_date = start_date
        previous_driver = db.get(Driver, assignment.driver_id)
        if previous_driver is not None and previous_driver.vehicle_id == assignment.vehicle_id:
            previous_driver.vehicle_id = None
    assignment = DriverAssignment(
        driver_id=driver.id, vehicle_id=vehicle.id, start_date=start_date,
        driver_name_snapshot=driver.name,
        vehicle_registration_snapshot=vehicle.registration,
    )
    db.add(assignment)
    driver.vehicle_id = vehicle.id
    try:
        db.commit()
        db.refresh(assignment)
    except IntegrityError as exc:
        db.rollback()
        raise HTTPException(status_code=409, detail="The driver or vehicle already has an active assignment.") from exc
    return {
        "id": assignment.id,
        "vehicle_id": assignment.vehicle_id,
        "vehicle_registration": vehicle.registration,
        "driver_id": assignment.driver_id,
        "driver_name": driver.name,
        "start_date": assignment.start_date,
        "end_date": assignment.end_date,
    }


@router.get("/{driver_id}/assignments")
def list_assignments(driver_id: int, db: Session = Depends(get_db)) -> list[dict]:
    if db.get(Driver, driver_id) is None:
        raise HTTPException(status_code=404, detail="Driver not found.")
    assignments = db.scalars(
        select(DriverAssignment)
        .where(DriverAssignment.driver_id == driver_id)
        .order_by(DriverAssignment.start_date.desc())
    ).all()
    return [
        {
            "id": item.id,
            "vehicle_id": item.vehicle_id,
            "vehicle_registration": item.vehicle.registration if item.vehicle else item.vehicle_registration_snapshot,
            "driver_id": item.driver_id,
            "driver_name": item.driver.name if item.driver else item.driver_name_snapshot,
            "start_date": item.start_date,
            "end_date": item.end_date,
        }
        for item in assignments
    ]


@router.get("/{driver_id}", response_model=DriverRead)
def get_driver(driver_id: int, db: Session = Depends(get_db)) -> DriverRead:
    driver = db.get(Driver, driver_id)
    if driver is None:
        raise HTTPException(status_code=404, detail="Driver not found.")
    return _driver_response(db, driver)


@router.put("/{driver_id}", response_model=DriverRead)
def edit_driver(driver_id: int, payload: DriverEdit, db: Session = Depends(get_db)) -> DriverRead:
    driver = db.get(Driver, driver_id)
    vehicle = db.get(Vehicle, payload.vehicle_id)
    if driver is None or not driver.is_active:
        raise HTTPException(status_code=404, detail="Active driver not found.")
    if vehicle is None or (vehicle.status != "active" and driver.vehicle_id != vehicle.id):
        raise HTTPException(status_code=409, detail="Choose an active vehicle that is not in maintenance.")
    active_vehicle_assignment = db.scalar(select(DriverAssignment).where(
        DriverAssignment.vehicle_id == vehicle.id,
        DriverAssignment.end_date.is_(None),
        DriverAssignment.driver_id != driver.id,
    ))
    if active_vehicle_assignment is not None:
        raise HTTPException(status_code=409, detail="This vehicle already has an active driver.")
    if payload.agreement_end_date and payload.agreement_end_date < payload.effective_date:
        raise HTTPException(status_code=422, detail="Agreement end date must be on or after its start date.")
    for assignment in db.scalars(select(DriverAssignment).where(
        DriverAssignment.driver_id == driver.id, DriverAssignment.end_date.is_(None)
    )).all():
        if payload.effective_date < assignment.start_date:
            raise HTTPException(status_code=422, detail="The agreement cannot start before the current vehicle assignment.")
        if assignment.vehicle_id != vehicle.id:
            assignment.end_date = payload.effective_date
    if driver.vehicle_id != vehicle.id:
        db.add(DriverAssignment(
            driver_id=driver.id, vehicle_id=vehicle.id, start_date=payload.effective_date,
            driver_name_snapshot=payload.name, vehicle_registration_snapshot=vehicle.registration,
        ))
    driver.name = payload.name
    driver.phone = payload.phone
    driver.identification_number = payload.identification_number
    driver.photo_data = payload.photo_data
    driver.qualifications = payload.qualifications
    driver.next_of_kin_name = payload.next_of_kin_name
    driver.next_of_kin_phone = payload.next_of_kin_phone
    driver.next_of_kin_id_number = payload.next_of_kin_id_number
    driver.id_document_data = payload.id_document_data
    driver.license_document_data = payload.license_document_data
    driver.license_expiry = payload.license_expiry
    driver.duty_status = payload.duty_status
    driver.joined_date = payload.joined_date
    driver.vehicle_id = vehicle.id
    previous = db.scalar(select(DriverAgreement).where(
        DriverAgreement.driver_id == driver.id, DriverAgreement.end_date.is_(None)
    ).order_by(DriverAgreement.effective_date.desc()))
    if previous is not None:
        if payload.effective_date < previous.effective_date:
            raise HTTPException(status_code=422, detail="A new agreement cannot start before the current agreement.")
        previous.end_date = payload.effective_date - timedelta(days=1)
    for obligation in db.scalars(select(PaymentObligation).where(
        PaymentObligation.driver_id == driver.id,
        PaymentObligation.due_date >= payload.effective_date,
    )).all():
        if not obligation.payments:
            db.delete(obligation)
    driver.payment_amount = payload.payment_amount
    driver.payment_frequency = payload.payment_frequency
    driver.first_due_date = payload.effective_date
    driver.agreement_end_date = payload.agreement_end_date
    db.add(DriverAgreement(
        driver_id=driver.id, driver_name_snapshot=driver.name,
        payment_amount=payload.payment_amount,
        payment_frequency=payload.payment_frequency,
        effective_date=payload.effective_date,
        scheduled_end_date=payload.agreement_end_date,
    ))
    db.flush()
    generate_obligations(db, driver, through=date.today() + timedelta(days=30))
    db.commit()
    db.refresh(driver)
    return _driver_response(db, driver)


@router.patch("/{driver_id}", response_model=DriverRead)
def update_driver(driver_id: int, payload: DriverUpdate, db: Session = Depends(get_db)) -> DriverRead:
    driver = db.get(Driver, driver_id)
    if driver is None:
        raise HTTPException(status_code=404, detail="Driver not found.")
    for key, value in payload.model_dump(exclude_unset=True).items():
        setattr(driver, key, value)
    db.commit()
    db.refresh(driver)
    return _driver_response(db, driver)


@router.patch("/{driver_id}/agreement", response_model=DriverRead)
def update_agreement(driver_id: int, payload: AgreementUpdate, db: Session = Depends(get_db)) -> DriverRead:
    return start_agreement(driver_id, DriverAgreementCreate(
        payment_amount=payload.payment_amount,
        payment_frequency=payload.payment_frequency,
        effective_date=payload.first_due_date,
        agreement_end_date=payload.agreement_end_date,
    ), db)


@router.post("/{driver_id}/agreements", response_model=DriverRead, status_code=status.HTTP_201_CREATED)
def start_agreement(driver_id: int, payload: DriverAgreementCreate, db: Session = Depends(get_db)) -> DriverRead:
    driver = db.get(Driver, driver_id)
    if driver is None or not driver.is_active:
        raise HTTPException(status_code=404, detail="Active driver not found.")
    if payload.agreement_end_date and payload.agreement_end_date < payload.effective_date:
        raise HTTPException(status_code=422, detail="Agreement end date must be on or after its start date.")
    previous = db.scalar(select(DriverAgreement).where(
        DriverAgreement.driver_id == driver.id, DriverAgreement.end_date.is_(None)
    ).order_by(DriverAgreement.effective_date.desc()))
    if previous is not None:
        if payload.effective_date < previous.effective_date:
            raise HTTPException(status_code=422, detail="A new agreement cannot start before the current agreement.")
        previous.end_date = payload.effective_date - timedelta(days=1)
    old_obligations = db.scalars(select(PaymentObligation).where(
        PaymentObligation.driver_id == driver.id,
        PaymentObligation.due_date >= payload.effective_date,
    )).all()
    for obligation in old_obligations:
        if not obligation.payments:
            db.delete(obligation)
    driver.payment_amount = payload.payment_amount
    driver.payment_frequency = payload.payment_frequency
    driver.first_due_date = payload.effective_date
    driver.agreement_end_date = payload.agreement_end_date
    agreement = DriverAgreement(
        driver_id=driver.id, driver_name_snapshot=driver.name,
        payment_amount=payload.payment_amount,
        payment_frequency=payload.payment_frequency,
        effective_date=payload.effective_date,
        scheduled_end_date=payload.agreement_end_date,
    )
    db.add(agreement)
    db.flush()
    generate_obligations(db, driver, through=date.today() + timedelta(days=30))
    db.commit()
    db.refresh(driver)
    return _driver_response(db, driver)
