from datetime import date, timedelta

from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.database import get_db
from app.models.reminder import Reminder
from app.models.vehicle import Vehicle
from app.models.vehicle_document import VehicleDocument
from app.schemas.operations import DocumentCreate, DocumentRead

router = APIRouter(prefix="/documents", tags=["documents"])


def _read(item: VehicleDocument) -> DocumentRead:
    return DocumentRead(
        id=item.id,
        vehicle_id=item.vehicle_id,
        vehicle_registration=item.vehicle.registration if item.vehicle else item.vehicle_registration_snapshot,
        name=item.name,
        document_number=item.document_number,
        issue_date=item.issue_date,
        expiry_date=item.expiry_date,
        file_reference=item.file_reference,
    )


def _sync_expiry_reminder(db: Session, item: VehicleDocument) -> None:
    existing = db.scalar(select(Reminder).where(Reminder.document_id == item.id))
    if item.vehicle_id is None:
        if existing is not None:
            existing.status = "dismissed"
            existing.is_read = True
        return
    if item.expiry_date is None:
        if existing is not None:
            db.delete(existing)
        return
    reminder_date = item.expiry_date - timedelta(days=30)
    if existing is None:
        existing = Reminder(
            category="document",
            title=f"{item.name} expiry",
            description=f"{item.name} for {item.vehicle.registration} expires {item.expiry_date.isoformat()}.",
            due_date=reminder_date,
            priority="high" if reminder_date <= date.today() else "normal",
            vehicle_id=item.vehicle_id,
            document_id=item.id,
        )
        db.add(existing)
    else:
        existing.due_date = reminder_date
        existing.title = f"{item.name} expiry"
        existing.description = f"{item.name} for {item.vehicle.registration} expires {item.expiry_date.isoformat()}."


@router.get("", response_model=list[DocumentRead])
def list_documents(vehicle_id: int | None = None, db: Session = Depends(get_db)) -> list[DocumentRead]:
    statement = select(VehicleDocument)
    if vehicle_id is not None:
        statement = statement.where(VehicleDocument.vehicle_id == vehicle_id)
    items = db.scalars(statement.order_by(VehicleDocument.expiry_date, VehicleDocument.name)).all()
    for item in items:
        _sync_expiry_reminder(db, item)
    db.commit()
    return [_read(item) for item in items]


@router.post("", response_model=DocumentRead, status_code=status.HTTP_201_CREATED)
def create_document(payload: DocumentCreate, db: Session = Depends(get_db)) -> DocumentRead:
    if db.get(Vehicle, payload.vehicle_id) is None:
        raise HTTPException(status_code=404, detail="Vehicle not found.")
    item = VehicleDocument(**payload.model_dump())
    db.add(item)
    db.flush()
    _sync_expiry_reminder(db, item)
    db.commit()
    db.refresh(item)
    return _read(item)


@router.delete("/{document_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_document(document_id: int, db: Session = Depends(get_db)) -> Response:
    item = db.get(VehicleDocument, document_id)
    if item is None:
        raise HTTPException(status_code=404, detail="Document not found.")
    db.delete(item)
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
