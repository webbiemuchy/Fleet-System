"""Store driver profile photos."""

from alembic import op
import sqlalchemy as sa


revision = "0006_driver_photos"
down_revision = "0005_deleted_projection"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("drivers", sa.Column("photo_data", sa.Text(), nullable=True))


def downgrade() -> None:
    op.drop_column("drivers", "photo_data")
