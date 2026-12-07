from __future__ import annotations

import re
from typing import Literal

from pydantic import Field, field_validator, model_validator

from .base import AccuracyM, Category, Latitude, Longitude, NonBlank, RequestModel

STRICT_EMAIL_RE = re.compile(
    r"^[a-zA-Z0-9](?:[a-zA-Z0-9._%+-]{0,62}[a-zA-Z0-9])?@"
    r"(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,24}$"
)
_PASS_UPPER_RE = re.compile(r"[A-Z]")
_PASS_DIGIT_RE = re.compile(r"\d")
_PASS_SYMBOL_RE = re.compile(r"[!@#$%^&*(),.?\":{}|<>_\-\[\]\\/+=~`;']")


def validate_strict_email(value: str) -> str:
    clean = value.strip().lower()
    if len(clean) > 254 or ".." in clean or not STRICT_EMAIL_RE.match(clean):
        raise ValueError("Format alamat email tidak valid.")
    return clean


def validate_strong_password(value: str) -> str:
    if len(value) < 8:
        raise ValueError("Password minimal 8 karakter.")
    if not _PASS_UPPER_RE.search(value):
        raise ValueError("Password harus mengandung minimal 1 huruf besar.")
    if not _PASS_DIGIT_RE.search(value):
        raise ValueError("Password harus mengandung minimal 1 angka.")
    if not _PASS_SYMBOL_RE.search(value):
        raise ValueError("Password harus mengandung minimal 1 simbol khusus.")
    return value


def _clean_survey_text(value: str, *, field_label: str, min_len: int) -> str:
    cleaned = " ".join(str(value or "").split()).strip()
    if len(cleaned) < min_len:
        raise ValueError(f"{field_label} minimal {min_len} karakter.")
    return cleaned


class LoginRequest(RequestModel):
    username_or_email: NonBlank
    password: NonBlank
    phone: str | None = None
    require_otp: bool = False
    otp_channel: Literal["email"] | None = None


class RegisterRequest(RequestModel):
    username: NonBlank
    phone: str | None = None
    email: NonBlank
    password: NonBlank
    accepted_privacy_terms: bool | None = None
    privacy_policy_version: str | None = Field(default=None, max_length=64)
    terms_version: str | None = Field(default=None, max_length=64)

    @field_validator("accepted_privacy_terms")
    @classmethod
    def _validate_privacy_terms(cls, value: bool | None) -> bool | None:
        if value is False:
            raise ValueError("Anda harus menyetujui Kebijakan Privasi dan Syarat & Ketentuan untuk mendaftar.")
        return value

    @field_validator("phone")
    @classmethod
    def _validate_phone(cls, value: str | None) -> str | None:
        if value is None or value == "":
            return None
        from backend.app.auth.validators import sanitize_indonesian_phone

        return sanitize_indonesian_phone(value, required=True)

    @field_validator("email")
    @classmethod
    def _validate_email(cls, value: str) -> str:
        return validate_strict_email(value)

    @field_validator("password")
    @classmethod
    def _validate_password_strength(cls, value: str) -> str:
        return validate_strong_password(value)


class VerifyOtpRequest(RequestModel):
    identifier: NonBlank
    otp_code: NonBlank


class RequestOtpRequest(RequestModel):
    identifier: NonBlank
    purpose: Literal["auto", "login", "register", "reset"] = "auto"


class PasswordResetRequestPayload(RequestModel):
    email: NonBlank = Field(max_length=254)
    client_origin: str | None = Field(default=None, max_length=256)

    @field_validator("email")
    @classmethod
    def _clean_email(cls, value: str) -> str:
        return validate_strict_email(value)


class PasswordResetVerifyOtpPayload(RequestModel):
    identifier: NonBlank = Field(max_length=254)
    otp_code: NonBlank = Field(max_length=12)


class VerifyCurrentPasswordPayload(RequestModel):
    current_password: NonBlank = Field(max_length=128)


class PasswordResetConfirmPayload(RequestModel):
    token: NonBlank = Field(max_length=128)
    new_password: NonBlank = Field(max_length=128)

    @field_validator("new_password")
    @classmethod
    def _check_strength(cls, value: str) -> str:
        return validate_strong_password(value)


class ProfileUpdateRequest(RequestModel):
    display_name: str | None = Field(default=None, max_length=50)
    bio: str | None = Field(default=None, max_length=120)
    phone: str | None = Field(default=None, max_length=30)
    linkedin: str | None = Field(default=None, max_length=240)
    instagram: str | None = Field(default=None, max_length=240)
    facebook: str | None = Field(default=None, max_length=240)
    avatar_data: str | None = Field(default=None, max_length=2_000_000)
    profession: str | None = Field(default=None, max_length=80)
    interest_text: str | None = Field(default=None, max_length=400)
    survey_offer_opt_in: bool | None = None
    tz_offset_minutes: int | None = Field(default=None, ge=-720, le=840)
    tz_name: str | None = Field(default=None, max_length=64)


class DeviceTimezoneRequest(RequestModel):
    tz_offset_minutes: int = Field(ge=-720, le=840)
    tz_name: str = Field(default="", max_length=64)


class MediaUploadRequest(RequestModel):
    kind: Literal["photo", "audio", "video"]
    mime_type: NonBlank
    data_base64: NonBlank
    file_name: str | None = Field(default=None, max_length=255)
    trim_start_s: float | None = Field(default=None, ge=0.0, le=600.0)
    trim_end_s: float | None = Field(default=None, ge=0.0, le=600.0)
    rotation_deg: int | None = Field(default=None, ge=0, le=270)
    duration_s: float | None = Field(default=None, ge=0.0, le=600.0)


class ChangePasswordRequest(RequestModel):
    current_password: str = Field(min_length=1, max_length=128)
    new_password: str = Field(min_length=8, max_length=128)


class DeleteAccountRequest(RequestModel):
    password: str | None = Field(default=None, min_length=1, max_length=128)
    confirmed: bool = False

    @model_validator(mode="after")
    def _require_password_or_confirmed(self) -> DeleteAccountRequest:
        if self.password is None and not self.confirmed:
            raise ValueError("Password confirmation or explicit delete confirmation is required.")
        return self


PresenceSource = Literal["gps", "manual", "network", "simulated"]
ClientSurface = Literal["flutter_app", "android_widget", "volunteer_web", "admin_web"]


class PresenceLocationRequest(RequestModel):
    latitude: Latitude
    longitude: Longitude
    location_source: PresenceSource = "gps"
    accuracy_m: AccuracyM | None = None
    heading: float | None = Field(default=None, ge=0.0, le=360.0)
    speed_mps: float | None = Field(default=None, ge=0.0, le=150.0)
    incident_id: str | None = Field(default=None, max_length=64)
    client_surface: ClientSurface = "flutter_app"
    device_id: str | None = Field(default=None, max_length=64)
    device_platform: str | None = Field(default=None, max_length=32)


class PresenceHeartbeatRequest(RequestModel):
    latitude: Latitude | None = None
    longitude: Longitude | None = None
    location_source: PresenceSource = "network"
    accuracy_m: AccuracyM | None = None
    incident_id: str | None = Field(default=None, max_length=64)
    client_surface: ClientSurface = "flutter_app"
    device_id: str | None = Field(default=None, max_length=64)
    device_platform: str | None = Field(default=None, max_length=32)


class DummyUserCreateRequest(RequestModel):
    username: str | None = Field(default=None, max_length=64)
    password: str = Field(min_length=4, max_length=128)
    display_name: str | None = Field(default=None, max_length=64)
    role: Literal["reporter", "volunteer", "responder", "admin"] = "volunteer"
    phone: str | None = Field(default=None, max_length=32)
    email: str | None = Field(default=None, max_length=120)
    verified: bool = True
    initial_lat: Latitude | None = None
    initial_lng: Longitude | None = None


class DummyUserUpdateRequest(RequestModel):
    display_name: str | None = Field(default=None, max_length=64)
    password: str | None = Field(default=None, min_length=4, max_length=128)
    role: Literal["reporter", "volunteer", "responder", "admin"] | None = None
    phone: str | None = Field(default=None, max_length=32)
    email: str | None = Field(default=None, max_length=120)
    verified: bool | None = None
    initial_lat: Latitude | None = None
    initial_lng: Longitude | None = None


class AdminCreateRequest(RequestModel):
    display_name: str | None = Field(default=None, max_length=64)
    password: str = Field(min_length=4, max_length=128)


class SurveySubmitRequest(RequestModel):
    profession: str = Field(min_length=2, max_length=80)
    interest_text: str = Field(min_length=4, max_length=400)
    offer_opt_in: bool = True

    @field_validator("profession")
    @classmethod
    def _validate_profession(cls, value: str) -> str:
        return _clean_survey_text(value, field_label="Profesi", min_len=2)

    @field_validator("interest_text")
    @classmethod
    def _validate_interest_text(cls, value: str) -> str:
        return _clean_survey_text(value, field_label="Deskripsi minat", min_len=4)


class SurveyPreviewRequest(RequestModel):
    profession: str = Field(default="", max_length=80)
    interest_text: str = Field(default="", max_length=400)
    sample_title: str | None = Field(default=None, max_length=160)
    sample_description: str | None = Field(default=None, max_length=500)
    sample_category: Category = "other"


class TriageAppealRequest(RequestModel):
    reason: str = Field(min_length=5, max_length=500)

    @field_validator("reason")
    @classmethod
    def _validate_reason(cls, value: str) -> str:
        cleaned = " ".join(str(value or "").split()).strip()
        if len(cleaned) < 5:
            raise ValueError("Alasan banding triase minimal 5 karakter.")
        return cleaned
