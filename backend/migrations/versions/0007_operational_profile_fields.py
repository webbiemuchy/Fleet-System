"""Add vehicle and driver fields used by the operations UI."""

from alembic import op
import sqlalchemy as sa


revision = "0007_operational_fields"
down_revision = "0006_driver_photos"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("vehicles", sa.Column("vin", sa.String(40), nullable=True))
    op.add_column("vehicles", sa.Column("chassis_number", sa.String(40), nullable=True))
    op.add_column("vehicles", sa.Column("fuel_type", sa.String(24), nullable=True))
    op.add_column("vehicles", sa.Column("insurance_expiry", sa.Date(), nullable=True))
    op.add_column("vehicles", sa.Column("weekly_rent_amount", sa.Numeric(10, 2), nullable=True))
    op.add_column("vehicles", sa.Column("photo_data", sa.Text(), nullable=True))

    op.add_column("drivers", sa.Column("license_expiry", sa.Date(), nullable=True))
    op.add_column(
        "drivers",
        sa.Column("duty_status", sa.String(16), server_default="on_duty", nullable=False),
    )
    op.add_column("drivers", sa.Column("rating", sa.Numeric(2, 1), nullable=True))
    op.add_column("drivers", sa.Column("trip_count", sa.Integer(), nullable=True))
    op.add_column("drivers", sa.Column("hours_worked", sa.Integer(), nullable=True))
    op.add_column("drivers", sa.Column("joined_date", sa.Date(), nullable=True))
    op.create_check_constraint(
        "ck_drivers_duty_status",
        "drivers",
        "duty_status IN ('on_duty', 'off_duty', 'on_leave')",
    )
    op.create_check_constraint(
        "ck_drivers_rating",
        "drivers",
        "rating IS NULL OR (rating >= 0 AND rating <= 5)",
    )


def downgrade() -> None:
    op.drop_constraint("ck_drivers_rating", "drivers", type_="check")
    op.drop_constraint("ck_drivers_duty_status", "drivers", type_="check")
    for column in ("joined_date", "hours_worked", "trip_count", "rating", "duty_status", "license_expiry"):
        op.drop_column("drivers", column)
    for column in ("photo_data", "weekly_rent_amount", "insurance_expiry", "fuel_type", "chassis_number", "vin"):
        op.drop_column("vehicles", column)
