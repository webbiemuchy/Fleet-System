from calendar import monthrange
from datetime import date, timedelta
from decimal import Decimal

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.database import get_db
from app.api.v1.drivers import generate_obligations
from app.api.v1.reminders import _sync_reminders
from app.models.driver import Driver
from app.models.expense import Expense
from app.models.payment import Payment
from app.models.payment_obligation import PaymentObligation
from app.models.reminder import Reminder
from app.models.vehicle import Vehicle

router = APIRouter(prefix="/analytics", tags=["analytics"])
ZERO = Decimal("0.00")


def _default_week() -> tuple[date, date]:
    today = date.today()
    start = today - timedelta(days=today.weekday())
    return start, start + timedelta(days=6)


def _range(start_date: date | None, end_date: date | None) -> tuple[date, date]:
    default_start, default_end = _default_week()
    start = start_date or default_start
    end = end_date or default_end
    if start > end:
        raise HTTPException(status_code=422, detail="start_date must not follow end_date.")
    if (end - start).days > 730:
        raise HTTPException(status_code=422, detail="Date ranges cannot exceed two years.")
    return start, end


def _periods(start: date, end: date) -> list[date]:
    if (end - start).days <= 31:
        return [start + timedelta(days=i) for i in range((end - start).days + 1)]
    months = []
    cursor = date(start.year, start.month, 1)
    while cursor <= end:
        months.append(cursor)
        cursor = date(cursor.year + (cursor.month == 12), cursor.month % 12 + 1, 1)
    return months


@router.get("/dashboard")
def dashboard(
    start_date: date | None = None,
    end_date: date | None = None,
    db: Session = Depends(get_db),
) -> dict:
    start, end = _range(start_date, end_date)
    for driver in db.scalars(select(Driver).where(Driver.is_active.is_(True))).all():
        generate_obligations(db, driver, through=end)
    _sync_reminders(db)
    db.flush()
    obligations = db.scalars(
        select(PaymentObligation)
        .where(
            PaymentObligation.due_date >= start,
            PaymentObligation.due_date <= end,
            PaymentObligation.is_excluded_from_projection.is_(False),
        )
    ).all()
    payments = db.scalars(
        select(Payment).where(Payment.payment_date >= start, Payment.payment_date <= end)
    ).all()
    expenses = db.scalars(
        select(Expense).where(
            Expense.expense_date >= start,
            Expense.expense_date <= end,
            Expense.payment_status == "paid",
        )
    ).all()
    received_by_obligation = {
        obligation.id: sum((payment.amount_received for payment in obligation.payments), ZERO)
        for obligation in obligations
    }
    outstanding = sum(
        (max(obligation.expected_amount - received_by_obligation[obligation.id], ZERO)
         for obligation in obligations), ZERO
    )
    overdue = [
        obligation for obligation in obligations
        if obligation.due_date < date.today()
        and received_by_obligation[obligation.id] < obligation.expected_amount
    ]
    expected = sum((item.expected_amount for item in obligations), ZERO)
    collected = sum((item.amount_received for item in payments), ZERO)
    total_expenses = sum((item.amount for item in expenses), ZERO)
    maintenance_expenses = sum((item.amount for item in expenses if item.category == "maintenance"), ZERO)

    buckets = _periods(start, end)
    income_series = []
    expense_series = []
    for bucket in buckets:
        if (end - start).days <= 31:
            bucket_start = bucket
            bucket_end = bucket
        else:
            bucket_start = bucket
            bucket_end = date(bucket.year, bucket.month, monthrange(bucket.year, bucket.month)[1])
        income = sum((item.amount_received for item in payments if bucket_start <= item.payment_date <= bucket_end), ZERO)
        cost = sum((item.amount for item in expenses if bucket_start <= item.expense_date <= bucket_end), ZERO)
        income_series.append({"period": bucket.isoformat(), "amount": income})
        expense_series.append({"period": bucket.isoformat(), "amount": cost})

    upcoming = db.scalars(
        select(Reminder).where(
            Reminder.status.not_in(["completed", "dismissed"]),
            ((Reminder.due_date >= date.today()) | (Reminder.due_mileage_km.is_not(None))),
        ).order_by(Reminder.due_date, Reminder.id).limit(5)
    ).all()
    return {
        "start_date": start,
        "end_date": end,
        "expected_income": expected,
        "collected_income": collected,
        "outstanding_payments": outstanding,
        "overdue_amount": sum((max(item.expected_amount - received_by_obligation[item.id], ZERO) for item in overdue), ZERO),
        "overdue_count": len(overdue),
        "total_expenses": total_expenses,
        "maintenance_expenses": maintenance_expenses,
        "net_operating_balance": collected - total_expenses,
        "income_series": income_series,
        "expense_series": expense_series,
        "upcoming_reminders": [
            {"id": item.id, "title": item.title, "description": item.description,
             "due_date": item.due_date, "due_mileage_km": item.due_mileage_km,
             "priority": item.priority, "vehicle_id": item.vehicle_id}
            for item in upcoming
        ],
    }


@router.get("/vehicles")
def vehicle_performance(
    start_date: date | None = None,
    end_date: date | None = None,
    db: Session = Depends(get_db),
) -> list[dict]:
    start, end = _range(start_date, end_date)
    for driver in db.scalars(select(Driver).where(Driver.is_active.is_(True))).all():
        generate_obligations(db, driver, through=end)
    db.flush()
    vehicles = db.scalars(select(Vehicle).order_by(Vehicle.registration)).all()
    results = []
    for vehicle in vehicles:
        payments = db.scalars(
            select(Payment).join(PaymentObligation)
            .where(PaymentObligation.vehicle_id == vehicle.id,
                   Payment.payment_date >= start, Payment.payment_date <= end)
        ).all()
        expenses = db.scalars(
            select(Expense).where(
                Expense.vehicle_id == vehicle.id,
                Expense.expense_date >= start,
                Expense.expense_date <= end,
                Expense.payment_status == "paid",
                Expense.responsible_party == "owner",
            )
        ).all()
        obligations = db.scalars(select(PaymentObligation).where(
            PaymentObligation.vehicle_id == vehicle.id,
            PaymentObligation.due_date >= start,
            PaymentObligation.due_date <= end,
            PaymentObligation.is_excluded_from_projection.is_(False),
        )).all()
        collected = sum((item.amount_received for item in payments), ZERO)
        costs = sum((item.amount for item in expenses), ZERO)
        received_current = {
            obligation.id: sum((payment.amount_received for payment in obligation.payments), ZERO)
            for obligation in obligations
        }
        outstanding = sum((max(item.expected_amount - received_current[item.id], ZERO) for item in obligations), ZERO)
        results.append({
            "vehicle_id": vehicle.id,
            "registration": vehicle.registration,
            "make": vehicle.make,
            "model": vehicle.model,
            "start_date": start,
            "end_date": end,
            "expected_income": sum((item.expected_amount for item in obligations), ZERO),
            "collected_income": collected,
            "outstanding_payments": outstanding,
            "owner_expenses": costs,
            "maintenance_expenses": sum((item.amount for item in expenses if item.category == "maintenance"), ZERO),
            "net_operating_balance": collected - costs,
        })
    return results
