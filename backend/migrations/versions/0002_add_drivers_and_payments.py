"""Add drivers, payment obligations, and owner-recorded payments."""

from alembic import op
import sqlalchemy as sa

revision = "0002_drivers_and_payments"
down_revision = "0001_create_vehicles"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "drivers",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("name", sa.String(length=120), nullable=False),
        sa.Column("phone", sa.String(length=40), nullable=True),
        sa.Column("vehicle_id", sa.Integer(), nullable=True),
        sa.Column("payment_amount", sa.Numeric(precision=10, scale=2), nullable=False),
        sa.Column("payment_frequency", sa.String(length=10), nullable=False),
        sa.Column("first_due_date", sa.Date(), nullable=False),
        sa.Column(
            "is_active",
            sa.Boolean(),
            server_default=sa.text("true"),
            nullable=False,
        ),
        sa.Column(
            "created_at",
            sa.DateTime(timezone=True),
            server_default=sa.func.now(),
            nullable=False,
        ),
        sa.CheckConstraint(
            "payment_amount > 0", name="ck_drivers_payment_amount_positive"
        ),
        sa.CheckConstraint(
            "payment_frequency IN ('weekly', 'monthly')",
            name="ck_drivers_payment_frequency",
        ),
        sa.ForeignKeyConstraint(["vehicle_id"], ["vehicles.id"], ondelete="SET NULL"),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_table(
        "payment_obligations",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("driver_id", sa.Integer(), nullable=False),
        sa.Column("due_date", sa.Date(), nullable=False),
        sa.Column("expected_amount", sa.Numeric(precision=10, scale=2), nullable=False),
        sa.CheckConstraint(
            "expected_amount > 0",
            name="ck_payment_obligations_amount_positive",
        ),
        sa.ForeignKeyConstraint(["driver_id"], ["drivers.id"], ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("id"),
        sa.UniqueConstraint("driver_id", "due_date", name="uq_obligation_driver_due_date"),
    )
    op.create_index(
        "ix_payment_obligations_driver_id", "payment_obligations", ["driver_id"]
    )
    op.create_table(
        "payments",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("obligation_id", sa.Integer(), nullable=False),
        sa.Column("amount_received", sa.Numeric(precision=10, scale=2), nullable=False),
        sa.Column("payment_date", sa.Date(), nullable=False),
        sa.Column("note", sa.Text(), nullable=True),
        sa.Column(
            "confirmed_at",
            sa.DateTime(timezone=True),
            server_default=sa.func.now(),
            nullable=False,
        ),
        sa.CheckConstraint(
            "amount_received > 0", name="ck_payments_amount_positive"
        ),
        sa.ForeignKeyConstraint(
            ["obligation_id"], ["payment_obligations.id"], ondelete="RESTRICT"
        ),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index("ix_payments_obligation_id", "payments", ["obligation_id"])


def downgrade() -> None:
    op.drop_index("ix_payments_obligation_id", table_name="payments")
    op.drop_table("payments")
    op.drop_index("ix_payment_obligations_driver_id", table_name="payment_obligations")
    op.drop_table("payment_obligations")
    op.drop_table("drivers")
