"""Exclude deleted entities' unpaid projections from financial summaries."""

from alembic import op
import sqlalchemy as sa


revision = "0005_deleted_projection"
down_revision = "0004_edit_offline_history"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "payment_obligations",
        sa.Column(
            "is_excluded_from_projection",
            sa.Boolean(),
            server_default=sa.false(),
            nullable=False,
        ),
    )
    op.execute(
        """
        UPDATE payment_obligations
        SET is_excluded_from_projection = TRUE
        WHERE (
            driver_id IS NULL
            OR (vehicle_id IS NULL AND vehicle_registration_snapshot IS NOT NULL)
        )
        AND expected_amount > COALESCE(
            (
                SELECT SUM(payments.amount_received)
                FROM payments
                WHERE payments.obligation_id = payment_obligations.id
            ),
            0
        )
        """
    )


def downgrade() -> None:
    op.drop_column("payment_obligations", "is_excluded_from_projection")
