"""Add assignments, operating records, reminders and profile fields."""

from datetime import date

from alembic import op
import sqlalchemy as sa


revision = "0003_product_records"
down_revision = "0002_drivers_and_payments"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("vehicles", sa.Column("vehicle_type", sa.String(60), nullable=True))
    op.add_column("vehicles", sa.Column("purchase_date", sa.Date(), nullable=True))
    op.add_column("vehicles", sa.Column("license_expiry", sa.Date(), nullable=True))
    op.add_column("vehicles", sa.Column("notes", sa.String(1000), nullable=True))
    op.add_column("drivers", sa.Column("identification_number", sa.String(40), nullable=True))
    op.add_column("drivers", sa.Column("agreement_end_date", sa.Date(), nullable=True))
    op.add_column("payments", sa.Column("method", sa.String(24), server_default="other", nullable=False))
    op.add_column("payments", sa.Column("idempotency_key", sa.String(64), nullable=True))
    op.create_unique_constraint("uq_payments_idempotency_key", "payments", ["idempotency_key"])
    op.add_column("payments", sa.Column("receipt_reference", sa.String(40), nullable=True))
    op.create_unique_constraint("uq_payments_receipt_reference", "payments", ["receipt_reference"])
    op.add_column("payment_obligations", sa.Column("vehicle_id", sa.Integer(), nullable=True))
    op.create_foreign_key(
        "fk_obligations_vehicle_id_vehicles", "payment_obligations", "vehicles",
        ["vehicle_id"], ["id"], ondelete="SET NULL"
    )
    op.create_index("ix_payment_obligations_vehicle_id", "payment_obligations", ["vehicle_id"])

    op.create_table(
        "driver_assignments",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("vehicle_id", sa.Integer(), sa.ForeignKey("vehicles.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("driver_id", sa.Integer(), sa.ForeignKey("drivers.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("start_date", sa.Date(), nullable=False),
        sa.Column("end_date", sa.Date(), nullable=True),
        sa.UniqueConstraint("vehicle_id", "driver_id", "start_date", name="uq_assignment_start"),
    )
    op.create_index("ix_driver_assignments_vehicle_id", "driver_assignments", ["vehicle_id"])
    op.create_index("ix_driver_assignments_driver_id", "driver_assignments", ["driver_id"])

    op.create_table(
        "expenses",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("description", sa.String(160), nullable=False),
        sa.Column("category", sa.String(40), nullable=False),
        sa.Column("amount", sa.Numeric(10, 2), nullable=False),
        sa.Column("expense_date", sa.Date(), nullable=False),
        sa.Column("vehicle_id", sa.Integer(), sa.ForeignKey("vehicles.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("driver_id", sa.Integer(), sa.ForeignKey("drivers.id", ondelete="SET NULL"), nullable=True),
        sa.Column("maintenance_id", sa.Integer(), nullable=True, unique=True),
        sa.Column("responsible_party", sa.String(10), nullable=False),
        sa.Column("payment_status", sa.String(12), server_default="paid", nullable=False),
        sa.Column("note", sa.Text(), nullable=True),
        sa.Column("receipt_reference", sa.String(120), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.CheckConstraint("amount > 0", name="ck_expenses_amount_positive"),
        sa.CheckConstraint("responsible_party IN ('owner', 'driver')", name="ck_expenses_responsible_party"),
        sa.CheckConstraint("payment_status IN ('paid', 'unpaid')", name="ck_expenses_payment_status"),
        sa.CheckConstraint("responsible_party != 'driver' OR driver_id IS NOT NULL", name="ck_driver_expense_driver_required"),
    )
    op.create_index("ix_expenses_expense_date", "expenses", ["expense_date"])
    op.create_index("ix_expenses_vehicle_id", "expenses", ["vehicle_id"])
    op.create_index("ix_expenses_driver_id", "expenses", ["driver_id"])

    op.create_table(
        "maintenance_records",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("vehicle_id", sa.Integer(), sa.ForeignKey("vehicles.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("category", sa.String(40), nullable=False),
        sa.Column("description", sa.String(200), nullable=False),
        sa.Column("service_date", sa.Date(), nullable=True),
        sa.Column("current_mileage_km", sa.Integer(), nullable=True),
        sa.Column("next_service_mileage_km", sa.Integer(), nullable=True),
        sa.Column("next_service_date", sa.Date(), nullable=True),
        sa.Column("estimated_cost", sa.Numeric(10, 2), nullable=True),
        sa.Column("actual_cost", sa.Numeric(10, 2), nullable=True),
        sa.Column("status", sa.String(16), server_default="scheduled", nullable=False),
        sa.Column("notes", sa.Text(), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.CheckConstraint("status IN ('scheduled', 'in_progress', 'completed', 'cancelled')", name="ck_maintenance_status"),
        sa.CheckConstraint("current_mileage_km IS NULL OR current_mileage_km >= 0", name="ck_maintenance_mileage_nonnegative"),
        sa.CheckConstraint("next_service_mileage_km IS NULL OR next_service_mileage_km >= 0", name="ck_maintenance_next_mileage_nonnegative"),
    )
    op.create_index("ix_maintenance_records_vehicle_id", "maintenance_records", ["vehicle_id"])

    op.create_table(
        "vehicle_documents",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("vehicle_id", sa.Integer(), sa.ForeignKey("vehicles.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("name", sa.String(120), nullable=False),
        sa.Column("document_number", sa.String(80), nullable=True),
        sa.Column("issue_date", sa.Date(), nullable=True),
        sa.Column("expiry_date", sa.Date(), nullable=True),
        sa.Column("file_reference", sa.String(200), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
    )
    op.create_index("ix_vehicle_documents_vehicle_id", "vehicle_documents", ["vehicle_id"])
    op.create_index("ix_vehicle_documents_expiry_date", "vehicle_documents", ["expiry_date"])

    op.create_table(
        "reminders",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("category", sa.String(24), nullable=False),
        sa.Column("title", sa.String(140), nullable=False),
        sa.Column("description", sa.Text(), nullable=False),
        sa.Column("due_date", sa.Date(), nullable=True),
        sa.Column("due_mileage_km", sa.Integer(), nullable=True),
        sa.Column("priority", sa.String(12), server_default="normal", nullable=False),
        sa.Column("status", sa.String(12), server_default="upcoming", nullable=False),
        sa.Column("is_read", sa.Boolean(), server_default=sa.text("false"), nullable=False),
        sa.Column("vehicle_id", sa.Integer(), sa.ForeignKey("vehicles.id", ondelete="SET NULL"), nullable=True),
        sa.Column("driver_id", sa.Integer(), sa.ForeignKey("drivers.id", ondelete="SET NULL"), nullable=True),
        sa.Column("maintenance_id", sa.Integer(), sa.ForeignKey("maintenance_records.id", ondelete="CASCADE"), nullable=True),
        sa.Column("document_id", sa.Integer(), sa.ForeignKey("vehicle_documents.id", ondelete="CASCADE"), nullable=True),
        sa.Column("obligation_id", sa.Integer(), sa.ForeignKey("payment_obligations.id", ondelete="CASCADE"), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.UniqueConstraint("maintenance_id", name="uq_reminders_maintenance"),
        sa.UniqueConstraint("document_id", name="uq_reminders_document"),
        sa.UniqueConstraint("obligation_id", name="uq_reminders_obligation"),
        sa.CheckConstraint("priority IN ('low', 'normal', 'high')", name="ck_reminders_priority"),
        sa.CheckConstraint("status IN ('upcoming', 'due', 'overdue', 'completed', 'dismissed')", name="ck_reminders_status"),
    )
    op.create_index("ix_reminders_due_date", "reminders", ["due_date"])

    bind = op.get_bind()
    drivers = sa.table(
        "drivers",
        sa.column("id", sa.Integer), sa.column("vehicle_id", sa.Integer),
        sa.column("first_due_date", sa.Date), sa.column("created_at", sa.DateTime),
    )
    obligations = sa.table(
        "payment_obligations", sa.column("driver_id", sa.Integer),
        sa.column("vehicle_id", sa.Integer),
    )
    assignments = sa.table(
        "driver_assignments", sa.column("vehicle_id", sa.Integer),
        sa.column("driver_id", sa.Integer), sa.column("start_date", sa.Date),
        sa.column("end_date", sa.Date),
    )
    rows = bind.execute(sa.select(drivers).where(drivers.c.vehicle_id.is_not(None))).mappings().all()
    grouped = {}
    for row in rows:
        grouped.setdefault(row["vehicle_id"], []).append(row)
    for vehicle_id, linked_drivers in grouped.items():
        linked_drivers.sort(key=lambda row: (
            row["created_at"].isoformat() if row["created_at"] else row["first_due_date"].isoformat(),
            row["id"],
        ))
        starts = [
            row["created_at"].date() if row["created_at"] else row["first_due_date"]
            for row in linked_drivers
        ]
        for index, row in enumerate(linked_drivers):
            bind.execute(assignments.insert().values(
                vehicle_id=vehicle_id,
                driver_id=row["id"],
                start_date=starts[index],
                end_date=starts[index + 1] if index + 1 < len(starts) else None,
            ))
    bind.execute(
        obligations.update().where(
            obligations.c.vehicle_id.is_(None)
        ).values(vehicle_id=sa.select(drivers.c.vehicle_id).where(drivers.c.id == obligations.c.driver_id).scalar_subquery())
    )
    op.create_index(
        "uq_driver_assignments_active_vehicle", "driver_assignments", ["vehicle_id"],
        unique=True, postgresql_where=sa.text("end_date IS NULL")
    )
    op.create_index(
        "uq_driver_assignments_active_driver", "driver_assignments", ["driver_id"],
        unique=True, postgresql_where=sa.text("end_date IS NULL")
    )


def downgrade() -> None:
    op.drop_index("uq_driver_assignments_active_driver", table_name="driver_assignments")
    op.drop_index("uq_driver_assignments_active_vehicle", table_name="driver_assignments")
    for table, index in [
        ("reminders", "ix_reminders_due_date"),
        ("vehicle_documents", "ix_vehicle_documents_expiry_date"),
        ("vehicle_documents", "ix_vehicle_documents_vehicle_id"),
        ("maintenance_records", "ix_maintenance_records_vehicle_id"),
        ("expenses", "ix_expenses_driver_id"),
        ("expenses", "ix_expenses_vehicle_id"),
        ("expenses", "ix_expenses_expense_date"),
        ("driver_assignments", "ix_driver_assignments_driver_id"),
        ("driver_assignments", "ix_driver_assignments_vehicle_id"),
    ]:
        op.drop_index(index, table_name=table)
    for table in ("reminders", "vehicle_documents", "maintenance_records", "expenses", "driver_assignments"):
        op.drop_table(table)
    op.drop_index("ix_payment_obligations_vehicle_id", table_name="payment_obligations")
    op.drop_constraint("fk_obligations_vehicle_id_vehicles", "payment_obligations", type_="foreignkey")
    op.drop_column("payment_obligations", "vehicle_id")
    op.drop_constraint("uq_payments_receipt_reference", "payments", type_="unique")
    op.drop_column("payments", "receipt_reference")
    op.drop_constraint("uq_payments_idempotency_key", "payments", type_="unique")
    op.drop_column("payments", "idempotency_key")
    op.drop_column("payments", "method")
    op.drop_column("drivers", "agreement_end_date")
    op.drop_column("drivers", "identification_number")
    op.drop_column("vehicles", "notes")
    op.drop_column("vehicles", "license_expiry")
    op.drop_column("vehicles", "purchase_date")
    op.drop_column("vehicles", "vehicle_type")
