from datetime import date

from sqlalchemy import Date, ForeignKey, Index, Integer, String, UniqueConstraint, text
from sqlalchemy.orm import Mapped, mapped_column, relationship
from app.core.tenant import TenantMixin

from app.core.database import Base


class DriverAssignment(TenantMixin, Base):
    __tablename__ = "driver_assignments"
    __table_args__ = (
        Index(
            "uq_driver_assignments_active_vehicle",
            "vehicle_id",
            unique=True,
            postgresql_where=text("end_date IS NULL"),
            sqlite_where=text("end_date IS NULL"),
        ),
        Index(
            "uq_driver_assignments_active_driver",
            "driver_id",
            unique=True,
            postgresql_where=text("end_date IS NULL"),
            sqlite_where=text("end_date IS NULL"),
        ),
        UniqueConstraint("vehicle_id", "driver_id", "start_date", name="uq_assignment_start"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    vehicle_id: Mapped[int | None] = mapped_column(
        ForeignKey("vehicles.id", ondelete="SET NULL"), nullable=True, index=True
    )
    driver_id: Mapped[int | None] = mapped_column(
        ForeignKey("drivers.id", ondelete="SET NULL"), nullable=True, index=True
    )
    start_date: Mapped[date] = mapped_column(Date, nullable=False)
    end_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    driver_name_snapshot: Mapped[str] = mapped_column(String(120), default="Deleted driver")
    vehicle_registration_snapshot: Mapped[str] = mapped_column(String(32), default="Deleted vehicle")

    vehicle = relationship("Vehicle")
    driver = relationship("Driver")
