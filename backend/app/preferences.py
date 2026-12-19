from datetime import datetime
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Depends
from pydantic import BaseModel, ConfigDict, Field, StrictBool, model_validator
from sqlalchemy import CheckConstraint, DateTime, ForeignKey, String, func, text, true, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Mapped, mapped_column

from app.api.v1.auth import PrivateRoute
from app.auth.dependencies import Database, get_current_user
from app.auth.errors import AuthError
from app.auth.schemas import UserResponse
from app.db.base import Base


class UserSettings(Base):
    __tablename__ = "user_settings"
    __table_args__ = (
        CheckConstraint("theme_mode IN ('DARK', 'LIGHT', 'SYSTEM')", name="ck_settings_theme"),
        CheckConstraint("currency = 'LKR'", name="ck_settings_currency"),
        CheckConstraint("bill_reminder_days BETWEEN 0 AND 30", name="ck_settings_lead_time"),
        CheckConstraint("version >= 1", name="ck_settings_version"),
    )

    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    theme_mode: Mapped[str] = mapped_column(String(6), server_default="DARK")
    currency: Mapped[str] = mapped_column(String(3), server_default="LKR")
    notifications_enabled: Mapped[bool] = mapped_column(server_default=true())
    budget_warning: Mapped[bool] = mapped_column(server_default=true())
    budget_overspending: Mapped[bool] = mapped_column(server_default=true())
    bill_reminder: Mapped[bool] = mapped_column(server_default=true())
    bill_overdue: Mapped[bool] = mapped_column(server_default=true())
    savings_milestone: Mapped[bool] = mapped_column(server_default=true())
    recurring_reminder: Mapped[bool] = mapped_column(server_default=true())
    bill_reminder_days: Mapped[int] = mapped_column(server_default=text("3"))
    version: Mapped[int] = mapped_column(server_default=text("1"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), onupdate=func.now()
    )


class Preferences(BaseModel):
    model_config = ConfigDict(from_attributes=True, extra="forbid")

    theme_mode: Literal["DARK", "LIGHT", "SYSTEM"] = "DARK"
    currency: Literal["LKR"] = "LKR"
    notifications_enabled: StrictBool = True
    budget_warning: StrictBool = True
    budget_overspending: StrictBool = True
    bill_reminder: StrictBool = True
    bill_overdue: StrictBool = True
    savings_milestone: StrictBool = True
    recurring_reminder: StrictBool = True
    bill_reminder_days: Annotated[int, Field(strict=True, ge=0, le=30)] = 3


Version = Annotated[int, Field(strict=True, ge=1, le=2_147_483_647)]


class SettingsView(Preferences):
    version: Version
    created_at: datetime
    updated_at: datetime


class SettingsPatch(Preferences):
    expected_version: Version

    @model_validator(mode="after")
    def require_changes(self):
        if self.model_fields_set == {"expected_version"}:
            raise ValueError("Specify at least one preference")
        return self


router = APIRouter(prefix="/settings", tags=["settings"], route_class=PrivateRoute)
Owner = Annotated[UserResponse, Depends(get_current_user)]


def provision(db: Database, owner: UUID) -> None:
    db.execute(insert(UserSettings).values(user_id=owner).on_conflict_do_nothing(
        index_elements=[UserSettings.user_id]
    ))


@router.get("")
def read_settings(owner: Owner, db: Database) -> SettingsView:
    provision(db, owner.id)
    result = SettingsView.model_validate(db.get(UserSettings, owner.id))
    db.commit()
    return result


@router.patch("")
def update_settings(data: SettingsPatch, owner: Owner, db: Database) -> SettingsView:
    provision(db, owner.id)
    fields = data.model_dump(exclude_unset=True, exclude={"expected_version"})
    record = db.scalar(
        update(UserSettings)
        .where(UserSettings.user_id == owner.id, UserSettings.version == data.expected_version)
        .values(**fields, version=UserSettings.version + 1)
        .returning(UserSettings)
    )
    if record is None:
        raise AuthError(409, "Settings changed. Reload and try again.")
    result = SettingsView.model_validate(record)
    db.commit()
    return result
