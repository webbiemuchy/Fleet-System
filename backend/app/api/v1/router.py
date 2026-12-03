from fastapi import APIRouter

from app.api.v1.drivers import router as drivers_router
from app.api.v1.analytics import router as analytics_router
from app.api.v1.documents import router as documents_router
from app.api.v1.expenses import router as expenses_router
from app.api.v1.maintenance import router as maintenance_router
from app.api.v1.payments import router as payments_router
from app.api.v1.reminders import router as reminders_router
from app.api.v1.vehicles import router as vehicles_router

api_router = APIRouter()
api_router.include_router(drivers_router)
api_router.include_router(analytics_router)
api_router.include_router(documents_router)
api_router.include_router(expenses_router)
api_router.include_router(maintenance_router)
api_router.include_router(payments_router)
api_router.include_router(reminders_router)
api_router.include_router(vehicles_router)


@api_router.get("/")
def api_status():
    return {"name": "MxM Fleet", "version": "1.0"}
