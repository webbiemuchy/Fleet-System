"""Support agreement history and permanent deletes with detached snapshots."""

from alembic import op
import sqlalchemy as sa

revision = "0004_edit_offline_history"
down_revision = "0003_product_records"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "api_idempotency_records",
        sa.Column("key", sa.String(128), primary_key=True),
        sa.Column("fingerprint", sa.String(64), nullable=False),
        sa.Column("response_status", sa.Integer(), nullable=True),
        sa.Column("response_body", sa.Text(), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
    )
    op.create_table(
        "driver_agreements",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("driver_id", sa.Integer(), nullable=True),
        sa.Column("driver_name_snapshot", sa.String(120), nullable=False),
        sa.Column("payment_amount", sa.Numeric(10, 2), nullable=False),
        sa.Column("payment_frequency", sa.String(10), nullable=False),
        sa.Column("effective_date", sa.Date(), nullable=False),
        sa.Column("end_date", sa.Date(), nullable=True),
        sa.Column("scheduled_end_date", sa.Date(), nullable=True),
        sa.ForeignKeyConstraint(["driver_id"], ["drivers.id"], ondelete="SET NULL"),
    )
    op.create_index("ix_driver_agreements_driver_id", "driver_agreements", ["driver_id"])
    op.create_index("uq_driver_agreements_current", "driver_agreements", ["driver_id"], unique=True, postgresql_where=sa.text("end_date IS NULL AND driver_id IS NOT NULL"), sqlite_where=sa.text("end_date IS NULL AND driver_id IS NOT NULL"))
    op.add_column("payment_obligations", sa.Column("driver_name_snapshot", sa.String(120), nullable=True))
    op.add_column("payment_obligations", sa.Column("vehicle_registration_snapshot", sa.String(32), nullable=True))
    op.add_column("payment_obligations", sa.Column("agreement_id", sa.Integer(), nullable=True))
    op.create_foreign_key("fk_obligations_agreement", "payment_obligations", "driver_agreements", ["agreement_id"], ["id"], ondelete="SET NULL")
    op.add_column("driver_assignments", sa.Column("driver_name_snapshot", sa.String(120), nullable=True))
    op.add_column("driver_assignments", sa.Column("vehicle_registration_snapshot", sa.String(32), nullable=True))
    op.add_column("expenses", sa.Column("vehicle_registration_snapshot", sa.String(32), nullable=True))
    op.add_column("expenses", sa.Column("driver_name_snapshot", sa.String(120), nullable=True))
    op.add_column("maintenance_records", sa.Column("vehicle_registration_snapshot", sa.String(32), nullable=True))
    op.add_column("vehicle_documents", sa.Column("vehicle_registration_snapshot", sa.String(32), nullable=True))
    op.add_column("reminders", sa.Column("driver_name_snapshot", sa.String(120), nullable=True))
    op.add_column("reminders", sa.Column("vehicle_registration_snapshot", sa.String(32), nullable=True))

    op.execute("""
        INSERT INTO driver_agreements (driver_id, driver_name_snapshot, payment_amount, payment_frequency, effective_date, scheduled_end_date)
        SELECT id, name, payment_amount, payment_frequency, first_due_date, agreement_end_date FROM drivers
    """)
    op.execute("""
        UPDATE payment_obligations SET
          driver_name_snapshot = COALESCE((SELECT name FROM drivers WHERE id = payment_obligations.driver_id), 'Deleted driver'),
          vehicle_registration_snapshot = (SELECT registration FROM vehicles WHERE id = payment_obligations.vehicle_id),
          agreement_id = (SELECT id FROM driver_agreements WHERE driver_id = payment_obligations.driver_id)
    """)
    op.execute("""
        UPDATE driver_assignments SET
          driver_name_snapshot = COALESCE((SELECT name FROM drivers WHERE id = driver_assignments.driver_id), 'Deleted driver'),
          vehicle_registration_snapshot = COALESCE((SELECT registration FROM vehicles WHERE id = driver_assignments.vehicle_id), 'Deleted vehicle')
    """)
    op.execute("UPDATE expenses SET vehicle_registration_snapshot = COALESCE((SELECT registration FROM vehicles WHERE id = expenses.vehicle_id), 'Deleted vehicle'), driver_name_snapshot = (SELECT name FROM drivers WHERE id = expenses.driver_id)")
    op.execute("UPDATE maintenance_records SET vehicle_registration_snapshot = COALESCE((SELECT registration FROM vehicles WHERE id = maintenance_records.vehicle_id), 'Deleted vehicle')")
    op.execute("UPDATE vehicle_documents SET vehicle_registration_snapshot = COALESCE((SELECT registration FROM vehicles WHERE id = vehicle_documents.vehicle_id), 'Deleted vehicle')")
    op.execute("UPDATE reminders SET driver_name_snapshot = (SELECT name FROM drivers WHERE id = reminders.driver_id)")
    op.execute("UPDATE reminders SET vehicle_registration_snapshot = (SELECT registration FROM vehicles WHERE id = reminders.vehicle_id)")
    for table, column, fallback in [
        ("payment_obligations", "driver_name_snapshot", "Deleted driver"),
        ("driver_assignments", "driver_name_snapshot", "Deleted driver"),
        ("driver_assignments", "vehicle_registration_snapshot", "Deleted vehicle"),
        ("expenses", "vehicle_registration_snapshot", "Deleted vehicle"),
        ("maintenance_records", "vehicle_registration_snapshot", "Deleted vehicle"),
        ("vehicle_documents", "vehicle_registration_snapshot", "Deleted vehicle"),
    ]:
        op.alter_column(table, column, nullable=False, server_default=fallback)

    # Existing PostgreSQL constraints are generated using the standard names.
    for table, col in [("payment_obligations", "driver_id"), ("driver_assignments", "driver_id"), ("driver_assignments", "vehicle_id"), ("expenses", "vehicle_id"), ("maintenance_records", "vehicle_id"), ("vehicle_documents", "vehicle_id")]:
        op.execute(f"ALTER TABLE {table} DROP CONSTRAINT {table}_{col}_fkey")
    for table, col in [("payment_obligations", "driver_id"), ("driver_assignments", "driver_id"), ("driver_assignments", "vehicle_id"), ("expenses", "vehicle_id"), ("maintenance_records", "vehicle_id"), ("vehicle_documents", "vehicle_id")]:
        op.alter_column(table, col, nullable=True)
    op.create_foreign_key("fk_obligations_driver_detach", "payment_obligations", "drivers", ["driver_id"], ["id"], ondelete="SET NULL")
    op.create_foreign_key("fk_assignments_driver_detach", "driver_assignments", "drivers", ["driver_id"], ["id"], ondelete="SET NULL")
    op.create_foreign_key("fk_assignments_vehicle_detach", "driver_assignments", "vehicles", ["vehicle_id"], ["id"], ondelete="SET NULL")
    op.create_foreign_key("fk_expenses_vehicle_detach", "expenses", "vehicles", ["vehicle_id"], ["id"], ondelete="SET NULL")
    op.create_foreign_key("fk_maintenance_vehicle_detach", "maintenance_records", "vehicles", ["vehicle_id"], ["id"], ondelete="SET NULL")
    op.create_foreign_key("fk_documents_vehicle_detach", "vehicle_documents", "vehicles", ["vehicle_id"], ["id"], ondelete="SET NULL")
    op.drop_constraint("ck_driver_expense_driver_required", "expenses", type_="check")
    op.create_check_constraint("ck_driver_expense_driver_required", "expenses", "responsible_party != 'driver' OR driver_id IS NOT NULL OR driver_name_snapshot IS NOT NULL")


def downgrade() -> None:
    raise RuntimeError("This migration preserves user history and cannot be safely downgraded.")
