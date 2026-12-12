import argparse
from getpass import getpass

from sqlalchemy import select

from app.core.auth import hash_password
from app.core.database import SessionLocal
from app.models.organization import Organization
from app.models.user import User


def main() -> None:
    parser = argparse.ArgumentParser(description="MxM account administration")
    sub = parser.add_subparsers(dest="command", required=True)
    create = sub.add_parser("create-user", help="Create an MxM sign-in account")
    create.add_argument("email")
    create.add_argument("display_name")
    create.add_argument("--role", choices=("admin", "user"), default="admin")
    args = parser.parse_args()
    password = getpass("Password (minimum 12 characters): ")
    if len(password) < 12:
        parser.error("Password must contain at least 12 characters.")
    with SessionLocal() as db:
        email = args.email.strip().lower()
        if db.scalar(select(User.id).where(User.email == email)) is not None:
            parser.error("An account with that email already exists.")
        organization = Organization(name=f"{args.display_name.strip()}'s Fleet")
        db.add(organization)
        db.flush()
        db.add(User(organization_id=organization.id, email=email,
                    display_name=args.display_name.strip(),
                    password_hash=hash_password(password), role=args.role,
                    email_verified=True))
        db.commit()
    print(f"Created {args.role} account for {email}.")


if __name__ == "__main__":
    main()
