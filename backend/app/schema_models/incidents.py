from __future__ import annotations

from typing import Literal

from pydantic import Field, field_validator, model_validator

from .base import AccuracyM, Category, Latitude, LocationSource, Longitude, NonBlank, RequestModel, Severity

SubmissionChannel = Literal["incident", "sos", "form"]

_CHANNEL_ALIASES = {
    "incident": "incident",
    "event": "incident",
    "form": "form",
    "inform": "form",
    "inform_event": "form",
    "homepage": "form",
    "homepage_inform": "form",
    "sos": "sos",
    "quick_sos": "sos",
}

_CATEGORY_ALIASES = {
    "medis": "medical",
    "medical": "medical",
    "kecelakaan": "accident",
    "accident": "accident",
    "kebakaran": "fire",
    "fire": "fire",
    "keamanan": "security",
    "security": "security",
    "fasilitas": "facility",
    "facility": "facility",
    "bencana alam": "facility",
    "bencana": "facility",
    "lainnya": "other",
    "other": "other",
    "sos": "sos",
}

_SEVERITY_ALIASES = {
    "p1": "critical",
    "emergency": "critical",
    "kritis": "critical",
    "critical": "critical",
    "p2": "high",
    "urgent": "high",
    "tinggi": "high",
    "high": "high",
    "p3": "medium",
    "moderate": "medium",
    "sedang": "medium",
    "medium": "medium",
    "p4": "low",
    "normal": "low",
    "rendah": "low",
    "low": "low",
}


class IncidentMediaAttachment(RequestModel):
    kind: Literal["photo", "video"]
    url: str | None = Field(default=None, max_length=256)
    data_base64: str | None = None
    mime_type: str | None = Field(default=None, max_length=128)
    file_name: str | None = Field(default=None, max_length=255)
    size_bytes: int | None = Field(default=None, ge=1, le=10 * 1024 * 1024)
    duration_s: float | None = Field(default=None, ge=0.0, le=600.0)
    trim_start_s: float | None = Field(default=None, ge=0.0, le=600.0)
    trim_end_s: float | None = Field(default=None, ge=0.0, le=600.0)
    rotation_deg: int | None = Field(default=None, ge=0, le=270)

    @field_validator("url", "mime_type", "file_name")
    @classmethod
    def _clean_opt(cls, value: str | None) -> str | None:
        if value is None:
            return None
        cleaned = value.strip()
        return cleaned or None

    @model_validator(mode="after")
    def _require_url_or_data(self) -> IncidentMediaAttachment:
        if not self.url and not (self.data_base64 and self.data_base64.strip()):
            raise ValueError("Setiap lampiran media harus menyertakan url atau data_base64.")
        return self


class _IncidentPayloadBase(RequestModel):
    latitude: Latitude
    longitude: Longitude
    location_source: LocationSource
    accuracy_m: AccuracyM | None = None
    description: str = ""
    reporter_name: NonBlank | None = None
    category: Category = "other"
    location_name: str | None = None
    location_token: str | None = Field(default=None, max_length=256)
    photo_data: str | None = None
    photo_mime_type: str | None = None
    photo_url: str | None = Field(default=None, max_length=128)
    video_url: str | None = Field(default=None, max_length=128)
    media_items: list[IncidentMediaAttachment] | None = Field(default=None, max_length=5)
    voice_data: str | None = None
    voice_mime_type: str | None = None
    voice_url: str | None = Field(default=None, max_length=128)
    voice_duration: str | None = None
    voice_transcript: str | None = Field(default=None, max_length=2000)
    channel: SubmissionChannel = "incident"
    quick_sos: bool = False
    tz_offset_minutes: int | None = Field(default=None, ge=-720, le=840)
    tz_name: str | None = Field(default=None, max_length=64)

    @field_validator("channel", mode="before")
    @classmethod
    def _normalize_channel(cls, value: object) -> object:
        return _CHANNEL_ALIASES.get(value.strip().lower(), value) if isinstance(value, str) else value

    @field_validator("photo_url", "video_url", "voice_url", "voice_transcript")
    @classmethod
    def _strip_optional_text(cls, value: str | None) -> str | None:
        if value is None:
            return None
        cleaned = value.strip()
        return cleaned or None

    @field_validator("category", mode="before")
    @classmethod
    def _normalize_category(cls, value: object) -> object:
        return _CATEGORY_ALIASES.get(value.strip().lower(), value) if isinstance(value, str) else value

    @field_validator("description")
    @classmethod
    def _strip_description(cls, value: str) -> str:
        return value.strip()


class SosRequest(_IncidentPayloadBase):
    category: Category = "sos"
    channel: SubmissionChannel = "sos"
    quick_sos: bool = True
    title: NonBlank | None = None
    severity: Severity = "critical"

    @field_validator("severity", mode="before")
    @classmethod
    def _normalize_severity(cls, value: object) -> object:
        return _SEVERITY_ALIASES.get(value.strip().lower(), value) if isinstance(value, str) else value


class IncidentCreateRequest(_IncidentPayloadBase):
    title: NonBlank | None = None
    severity: Severity = "medium"

    @field_validator("severity", mode="before")
    @classmethod
    def _normalize_severity(cls, value: object) -> object:
        return _SEVERITY_ALIASES.get(value.strip().lower(), value) if isinstance(value, str) else value

    @model_validator(mode="after")
    def _require_title_for_regular_channel(self) -> IncidentCreateRequest:
        if self.channel != "sos" and not self.quick_sos and self.title is None:
            raise ValueError("title is required unless submitted on the SOS channel.")
        return self


EventIntakeRequest = IncidentCreateRequest
