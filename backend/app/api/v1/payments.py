from datetime import date, timedelta
from decimal import Decimal
from uuid import uuid4

from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import select
from sqlalchemy.orm import Session, selectinload

from app.api.v1.drivers import generate_obligations
from app.core.database import get_db
from app.models.driver import Driver
from app.models.payment import Payment
from app.models.payment_obligation import PaymentObligation
from app.models.vehicle import Vehicle
from app.schemas.payment import PaymentCreate, PaymentObligationRead, PaymentRead

router = APIRouter(prefix="/payments", tags=["payments"])


def _payment_status(
    *,
    due_date: date,
    expected_amount: Decimal,
    amount_received: Decimal,
    today: date,
) -> str:
    if amount_received >= expected_amount:
        return "paid"
    if amount_received > 0:
        return "partially_paid"
    if due_date < today:
        return "overdue"
    if due_date == today:
        return "due"
    return "upcoming"


@router.get("", response_model=list[PaymentObligationRead])
def list_payment_obligations(
    driver_id: int | None = Query(default=None, gt=0),
    db: Session = Depends(get_db),
) -> list[PaymentObligationRead]:
    drivers = db.scalars(select(Driver).where(Driver.is_active.is_(True))).all()
    through = date.today() + timedelta(days=30)
    for driver in drivers:
        generate_obligations(db, driver, through=through)
    db.commit()

    statement = (
        select(PaymentObligation)
        .options(
            selectinload(PaymentObligation.payments),
            selectinload(PaymentObligation.driver).selectinload(Driver.vehicle),
        )
    )
    if driver_id is not None:
        statement = statement.where(PaymentObligation.driver_id == driver_id)
    obligations = db.scalars(
        statement.order_by(PaymentObligation.due_date, PaymentObligation.id)
    ).all()

    today = date.today()
    result: list[PaymentObligationRead] = []
    for obligation in obligations:
        amount_received = sum(
            (payment.amount_received for payment in obligation.payments), Decimal("0")
        )
        result.append(
            PaymentObligationRead(
                id=obligation.id,
                is_excluded_from_projection=obligation.is_excluded_from_projection,
                driver_id=obligation.driver_id,
                driver_name=obligation.driver.name if obligation.driver else obligation.driver_name_snapshot,
                vehicle_registration=(
                    db.get(Vehicle, obligation.vehicle_id).registration
                    if obligation.vehicle_id and db.get(Vehicle, obligation.vehicle_id)
                    else obligation.vehicle_registration_snapshot
                ),
                vehicle_id=obligation.vehicle_id,
                due_date=obligation.due_date,
                expected_amount=obligation.expected_amount,
                amount_received=amount_received,
                outstanding_amount=max(
                    obligation.expected_amount - amount_received, Decimal("0")
                ),
                status=_payment_status(
                    due_date=obligation.due_date,
                    expected_amount=obligation.expected_amount,
                    amount_received=amount_received,
                    today=today,
                ),
                payments=[
                    PaymentRead.model_validate(payment)
                    for payment in sorted(
                        obligation.payments,
                        key=lambda item: (item.payment_date, item.confirmed_at),
                    )
                ],
            )
        )
    return result


@router.post("", response_model=PaymentRead, status_code=status.HTTP_201_CREATED)
def record_payment(payload: PaymentCreate, db: Session = Depends(get_db)) -> Payment:
    if payload.idempotency_key:
        previous = db.scalar(
            select(Payment).where(Payment.idempotency_key == payload.idempotency_key)
        )
        if previous is not None:
            if (
                previous.obligation_id != payload.obligation_id
                or previous.amount_received != payload.amount_received
                or previous.payment_date != payload.payment_date
                or previous.method != payload.method
            ):
                raise HTTPException(status_code=409, detail="This payment request key was already used for different payment details.")
            return previous
    obligation = db.scalar(
        select(PaymentObligation)
        .where(PaymentObligation.id == payload.obligation_id)
        .with_for_update()
    )
    if obligation is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Payment obligation not found.",
        )
    payments = db.scalars(
        select(Payment).where(Payment.obligation_id == obligation.id)
    ).all()
    total_received = sum(
        (payment.amount_received for payment in payments), Decimal("0")
    )
    outstanding = obligation.expected_amount - total_received
    if outstanding <= 0:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="This payment obligation is already fully paid.",
        )
    if payload.amount_received > outstanding:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=f"Amount received cannot exceed the outstanding balance of {outstanding:.2f}.",
        )

    payment = Payment(
        obligation_id=obligation.id,
        amount_received=payload.amount_received,
        payment_date=payload.payment_date,
        note=payload.note or None,
        method=payload.method,
        idempotency_key=payload.idempotency_key,
    )
    db.add(payment)
    db.flush()
    payment.receipt_reference = f"MXM-{payment.id:08d}-{uuid4().hex[:4].upper()}"
    db.commit()
    db.refresh(payment)
    return payment
