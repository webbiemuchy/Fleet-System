"""Create vehicles table."""

from alembic import op
import sqlalchemy as sa

revision = "0001_create_vehicles"
down_revision = None
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "vehicles",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("registration", sa.String(length=32), nullable=False),
        sa.Column("make", sa.String(length=80), nullable=False),
        sa.Column("model", sa.String(length=80), nullable=False),
        sa.Column("year", sa.Integer(), nullable=False),
        sa.Column(
            "status",
            sa.String(length=20),
            server_default=sa.text("'active'"),
            nullable=False,
        ),
        sa.Column("odometer_km", sa.Integer(), nullable=True),
        sa.Column(
            "created_at",
            sa.DateTime(timezone=True),
            server_default=sa.func.now(),
            nullable=False,
        ),
        sa.Column(
            "updated_at",
            sa.DateTime(timezone=True),
            server_default=sa.func.now(),
            nullable=False,
        ),
        sa.CheckConstraint("year BETWEEN 1886 AND 2100", name="ck_vehicles_year"),
        sa.CheckConstraint(
            "odometer_km IS NULL OR odometer_km >= 0",
            name="ck_vehicles_odometer_nonnegative",
        ),
        sa.CheckConstraint(
            "status IN ('active', 'maintenance', 'inactive')",
            name="ck_vehicles_status",
        ),
        sa.UniqueConstraint("registration", name="uq_vehicles_registration"),
    )

def downgrade() -> None:
    op.drop_table("vehicles")
