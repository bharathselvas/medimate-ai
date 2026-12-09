from fastapi import APIRouter

from app.api.v1.allergies import router as allergies_router
from app.api.v1.conditions import router as conditions_router
from app.api.v1.chat import router as chat_router
from app.api.v1.dose_events import router as dose_events_router
from app.api.v1.drug_safety import router as drug_safety_router
from app.api.v1.knowledge import router as knowledge_router
from app.api.v1.medications import router as medications_router
from app.api.v1.profile import router as profile_router
from app.api.v1.prescriptions import router as prescriptions_router
from app.api.v1.schedules import router as schedules_router
from app.api.v1.stock import router as stock_router

router = APIRouter(prefix="/api/v1")
router.include_router(profile_router)
router.include_router(prescriptions_router)
router.include_router(allergies_router)
router.include_router(conditions_router)
router.include_router(medications_router)
router.include_router(schedules_router)
router.include_router(dose_events_router)
router.include_router(stock_router)
router.include_router(chat_router)
router.include_router(knowledge_router)
router.include_router(drug_safety_router)
