"""Store driver documents and kin details; extend vehicle profile."""

from alembic import op
import sqlalchemy as sa


revision = "0009_driver_vehicle_profiles"
down_revision = "0008_user_auth"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("drivers", sa.Column("qualifications", sa.String(1000), nullable=True))
    op.add_column("drivers", sa.Column("next_of_kin_name", sa.String(120), nullable=True))
    op.add_column("drivers", sa.Column("next_of_kin_phone", sa.String(40), nullable=True))
    op.add_column("drivers", sa.Column("next_of_kin_id_number", sa.String(40), nullable=True))
    op.add_column("drivers", sa.Column("id_document_data", sa.Text(), nullable=True))
    op.add_column("drivers", sa.Column("license_document_data", sa.Text(), nullable=True))

    op.add_column("vehicles", sa.Column("colour", sa.String(40), nullable=True))
    op.add_column(
        "vehicles",
        sa.Column(
            "checklist",
            sa.JSON(),
            server_default=sa.text("'{}'"),
            nullable=False,
        ),
    )

    # Keep legacy values in the database for existing records. These fields
    # are removed from the product API and screens without deleting history.


def downgrade() -> None:
    op.drop_column("vehicles", "checklist")
    op.drop_column("vehicles", "colour")
    for column in (
        "license_document_data",
        "id_document_data",
        "next_of_kin_id_number",
        "next_of_kin_phone",
        "next_of_kin_name",
        "qualifications",
    ):
        op.drop_column("drivers", column)
