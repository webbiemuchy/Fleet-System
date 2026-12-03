from datetime import date

from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.database import get_db
from app.models.driver import Driver
from app.models.expense import Expense
from app.models.vehicle import Vehicle
from app.schemas.operations import ExpenseCreate, ExpenseRead, ExpenseUpdate

router = APIRouter(prefix="/expenses", tags=["expenses"])


def _read(expense: Expense) -> ExpenseRead:
    return ExpenseRead(
        id=expense.id,
        description=expense.description,
        category=expense.category,
        amount=expense.amount,
        expense_date=expense.expense_date,
        vehicle_id=expense.vehicle_id,
        vehicle_registration=expense.vehicle.registration if expense.vehicle else expense.vehicle_registration_snapshot,
        driver_id=expense.driver_id,
        driver_name=expense.driver.name if expense.driver else expense.driver_name_snapshot,
        responsible_party=expense.responsible_party,
        payment_status=expense.payment_status,
        note=expense.note,
        receipt_reference=expense.receipt_reference,
        maintenance_id=expense.maintenance_id,
    )


@router.get("", response_model=list[ExpenseRead])
def list_expenses(
    vehicle_id: int | None = Query(default=None, gt=0),
    driver_id: int | None = Query(default=None, gt=0),
    category: str | None = None,
    responsible_party: str | None = Query(default=None, pattern="^(owner|driver)$"),
    start_date: date | None = None,
    end_date: date | None = None,
    db: Session = Depends(get_db),
) -> list[ExpenseRead]:
    statement = select(Expense).outerjoin(Vehicle).outerjoin(Driver)
    if vehicle_id is not None:
        statement = statement.where(Expense.vehicle_id == vehicle_id)
    if driver_id is not None:
        statement = statement.where(Expense.driver_id == driver_id)
    if category:
        statement = statement.where(Expense.category == category)
    if responsible_party:
        statement = statement.where(Expense.responsible_party == responsible_party)
    if start_date:
        statement = statement.where(Expense.expense_date >= start_date)
    if end_date:
        statement = statement.where(Expense.expense_date <= end_date)
    if start_date and end_date and start_date > end_date:
        raise HTTPException(status_code=422, detail="start_date must not follow end_date.")
    return [_read(item) for item in db.scalars(statement.order_by(Expense.expense_date.desc(), Expense.id.desc())).all()]


@router.post("", response_model=ExpenseRead, status_code=status.HTTP_201_CREATED)
def create_expense(payload: ExpenseCreate, db: Session = Depends(get_db)) -> ExpenseRead:
    vehicle = db.get(Vehicle, payload.vehicle_id)
    if vehicle is None:
        raise HTTPException(status_code=404, detail="Vehicle not found.")
    driver = db.get(Driver, payload.driver_id) if payload.driver_id else None
    if payload.driver_id and driver is None:
        raise HTTPException(status_code=404, detail="Driver not found.")
    if driver is not None and payload.responsible_party == "driver":
        from app.models.driver_assignment import DriverAssignment

        assignment = db.scalar(
            select(DriverAssignment).where(
                DriverAssignment.vehicle_id == payload.vehicle_id,
                DriverAssignment.driver_id == driver.id,
                DriverAssignment.start_date <= payload.expense_date,
                (DriverAssignment.end_date.is_(None)) | (DriverAssignment.end_date >= payload.expense_date),
            )
        )
        if assignment is None:
            raise HTTPException(status_code=422, detail="The selected driver was not assigned to this vehicle on the expense date.")
    expense = Expense(**payload.model_dump())
    db.add(expense)
    db.commit()
    db.refresh(expense)
    return _read(expense)


@router.patch("/{expense_id}", response_model=ExpenseRead)
def update_expense(expense_id: int, payload: ExpenseUpdate, db: Session = Depends(get_db)) -> ExpenseRead:
    expense = db.get(Expense, expense_id)
    if expense is None:
        raise HTTPException(status_code=404, detail="Expense not found.")
    changes = payload.model_dump(exclude_unset=True)
    driver_id = changes.get("driver_id", expense.driver_id)
    responsibility = changes.get("responsible_party", expense.responsible_party)
    if responsibility == "driver" and driver_id is None:
        raise HTTPException(status_code=422, detail="A driver must be selected for a driver-responsible expense.")
    if driver_id is not None and db.get(Driver, driver_id) is None:
        raise HTTPException(status_code=404, detail="Driver not found.")
    for key, value in changes.items():
        setattr(expense, key, value)
    db.commit()
    db.refresh(expense)
    return _read(expense)


@router.delete("/{expense_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_expense(expense_id: int, db: Session = Depends(get_db)) -> Response:
    expense = db.get(Expense, expense_id)
    if expense is None:
        raise HTTPException(status_code=404, detail="Expense not found.")
    db.delete(expense)
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
