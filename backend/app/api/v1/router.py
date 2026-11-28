from fastapi import APIRouter

from app.api.v1.auth import router as auth_router
from app.api.v1.bills import router as bills_router
from app.api.v1.budgets import router as budgets_router
from app.api.v1.categories import router as categories_router
from app.api.v1.dashboard import router as dashboard_router
from app.api.v1.expenses import router as expenses_router
from app.api.v1.health import router as health_router
from app.api.v1.incomes import router as incomes_router
from app.api.v1.recurring import router as recurring_router
from app.api.v1.savings import router as savings_router
from app.api.v1.transfers import router as transfers_router
from app.api.v1.users import router as users_router
from app.api.v1.wallets import router as wallets_router

router = APIRouter(prefix="/api/v1")
router.include_router(health_router)
router.include_router(auth_router)
router.include_router(users_router)
router.include_router(categories_router)
router.include_router(wallets_router)
router.include_router(incomes_router)
router.include_router(expenses_router)
router.include_router(transfers_router)
router.include_router(dashboard_router)
router.include_router(budgets_router)
router.include_router(savings_router)
router.include_router(recurring_router)
router.include_router(bills_router)
