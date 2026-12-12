"""Add isolated fleet workspaces and verified email accounts.

This release deliberately clears existing fleet data and accounts to start
with a clean production workspace, as requested.
"""

from alembic import op
import sqlalchemy as sa


revision = "0010_workspaces_email_verification"
down_revision = "0009_driver_vehicle_profiles"
branch_labels = None
depends_on = None

TENANT_TABLES = (
    "vehicles",
    "drivers",
    "driver_assignments",
    "driver_agreements",
    "payment_obligations",
    "payments",
    "expenses",
    "maintenance_records",
    "vehicle_documents",
    "reminders",
)


def upgrade() -> None:
    op.execute(sa.text(
        "TRUNCATE TABLE api_idempotency_records, reminders, payments, "
        "payment_obligations, driver_agreements, driver_assignments, expenses, "
        "maintenance_records, vehicle_documents, drivers, vehicles, users "
        "RESTART IDENTITY CASCADE"
    ))

    op.create_table(
        "organizations",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("name", sa.String(length=160), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
    )

    for table in TENANT_TABLES:
        op.add_column(table, sa.Column("organization_id", sa.Integer(), nullable=False))
        op.create_foreign_key(
            f"fk_{table}_organization_id_organizations",
            table,
            "organizations",
            ["organization_id"],
            ["id"],
            ondelete="CASCADE",
        )
        op.create_index(f"ix_{table}_organization_id", table, ["organization_id"])

    op.drop_constraint("uq_vehicles_registration", "vehicles", type_="unique")
    op.create_unique_constraint(
        "uq_vehicles_org_registration", "vehicles", ["organization_id", "registration"]
    )

    op.add_column("users", sa.Column("organization_id", sa.Integer(), nullable=False))
    op.create_foreign_key(
        "fk_users_organization_id_organizations",
        "users",
        "organizations",
        ["organization_id"],
        ["id"],
        ondelete="CASCADE",
    )
    op.create_index("ix_users_organization_id", "users", ["organization_id"])
    op.alter_column("users", "password_hash", existing_type=sa.String(length=512), nullable=True)
    op.add_column("users", sa.Column("email_verified", sa.Boolean(), server_default=sa.false(), nullable=False))
    op.add_column("users", sa.Column("verification_code_hash", sa.String(length=64), nullable=True))
    op.add_column("users", sa.Column("verification_expires_at", sa.DateTime(timezone=True), nullable=True))
    op.add_column("users", sa.Column("verification_attempts", sa.Integer(), server_default="0", nullable=False))
    op.add_column("users", sa.Column("verification_sent_at", sa.DateTime(timezone=True), nullable=True))
    op.add_column("users", sa.Column("verification_window_started_at", sa.DateTime(timezone=True), nullable=True))
    op.add_column("users", sa.Column("verification_send_count", sa.Integer(), server_default="0", nullable=False))


def downgrade() -> None:
    raise RuntimeError(
        "This migration clears existing production data and cannot be safely downgraded."
    )
