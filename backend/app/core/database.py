from sqlalchemy import create_engine
from sqlalchemy import event
from sqlalchemy.orm import DeclarativeBase, Session, sessionmaker, with_loader_criteria

from app.core.config import settings
from app.core.tenant import TenantMixin


engine = create_engine(settings.database_url, pool_pre_ping=True)
SessionLocal = sessionmaker(bind=engine, autocommit=False, autoflush=False)


@event.listens_for(Session, "do_orm_execute")
def _scope_tenant_queries(execute_state):
    organization_id = execute_state.session.info.get("organization_id")
    if organization_id is None:
        return
    if execute_state.is_select:
        execute_state.statement = execute_state.statement.options(
            with_loader_criteria(
                TenantMixin,
                lambda model: model.organization_id == organization_id,
                include_aliases=True,
            )
        )
    elif execute_state.is_update or execute_state.is_delete:
        mapper = execute_state.bind_arguments.get("mapper")
        if mapper is not None and issubclass(mapper.class_, TenantMixin):
            execute_state.statement = execute_state.statement.where(
                mapper.class_.organization_id == organization_id
            )


@event.listens_for(Session, "before_flush")
def _stamp_tenant_rows(session, _flush_context, _instances):
    organization_id = session.info.get("organization_id")
    for item in session.new:
        if isinstance(item, TenantMixin):
            if organization_id is None:
                raise ValueError("Tenant data cannot be changed outside an authenticated workspace.")
            item.organization_id = organization_id
    for item in session.dirty.union(session.deleted):
        if isinstance(item, TenantMixin) and item.organization_id != organization_id:
            raise ValueError("Workspace data cannot be changed by another workspace.")


class Base(DeclarativeBase):
    pass


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
