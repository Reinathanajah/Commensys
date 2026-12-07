from __future__ import annotations

from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from .base import Category, NonBlank, RequestModel, Urgency

CallSignalKind = Literal[
    "offer",
    "answer",
    "candidate",
    "renegotiate_offer",
    "renegotiate_answer",
    "livekit_join",
    "livekit_leave",
    "media_mode",
    "group_roster",
    "hangup",
    "reject",
    "ringing",
    "busy",
    "cam_state",
]
CallMediaKind = Literal["voice", "video"]


class CallSignalRequest(BaseModel):
    """Signal packet sent between two participants of the same active event."""

    model_config = ConfigDict(populate_by_name=True, extra="forbid")

    signal_type: CallSignalKind = Field(..., alias="signalType")
    call_id: str = Field(
        ...,
        alias="callId",
        min_length=4,
        max_length=80,
        pattern=r"^[a-zA-Z0-9:_-]+$",
    )
    nonce: str = Field(..., min_length=6, max_length=120)
    media_type: CallMediaKind = Field(default="voice", alias="mediaType")
    payload: dict[str, Any] = Field(default_factory=dict)


class CallSessionMergeRequest(BaseModel):
    """Request to merge 2+ active call sessions into one unified Lego/LiveKit session."""

    model_config = ConfigDict(populate_by_name=True, extra="forbid")

    group_id: str = Field(..., alias="groupId", min_length=2, max_length=80, pattern=r"^[a-zA-Z0-9:_-]+$")
    session_ids: list[str] = Field(..., alias="sessionIds", min_length=2, max_length=50)
    media_type: CallMediaKind | None = Field(default=None, alias="mediaType")
    major_block_session_ids: list[str] = Field(default_factory=list, alias="majorBlockSessionIds", max_length=50)
    participants: list[dict[str, Any]] = Field(default_factory=list)


class CallSessionSplitRequest(BaseModel):
    """Request to separate one call out of a merged Lego group session."""

    model_config = ConfigDict(populate_by_name=True, extra="forbid")

    merged_session_id: str = Field(
        ..., alias="mergedSessionId", min_length=2, max_length=96, pattern=r"^[a-zA-Z0-9:_-]+$"
    )
    detached_call_id: str = Field(
        ..., alias="detachedCallId", min_length=4, max_length=80, pattern=r"^[a-zA-Z0-9:_-]+$"
    )
    detached_user_id: str = Field(..., alias="detachedUserId", min_length=1, max_length=80)
    media_type: CallMediaKind | None = Field(default=None, alias="mediaType")
    remaining_call_ids: list[str] = Field(default_factory=list, alias="remainingCallIds", max_length=50)


class CallSessionMediaRequest(BaseModel):
    """Request to update the persisted media mode (voice/video) of a call session."""

    model_config = ConfigDict(populate_by_name=True, extra="forbid")

    media_type: CallMediaKind = Field(..., alias="mediaType")


class LiveKitTokenRequest(BaseModel):
    """Request a participant-scoped LiveKit SFU token for an active call room."""

    model_config = ConfigDict(populate_by_name=True, extra="forbid")

    session_id: str = Field(..., alias="sessionId", min_length=2, max_length=96, pattern=r"^[a-zA-Z0-9:_-]+$")
    room_name: str | None = Field(default=None, alias="roomName", max_length=96)


class EventGroupCallAddRequest(BaseModel):
    """Request by an active event call participant to invite another registered event participant."""

    model_config = ConfigDict(populate_by_name=True, extra="forbid")

    call_id: str = Field(..., alias="callId", min_length=4, max_length=96, pattern=r"^[a-zA-Z0-9:_-]+$")
    target_user_id: str = Field(..., alias="targetUserId", min_length=1, max_length=80)
    media_type: CallMediaKind | None = Field(default=None, alias="mediaType")


class EventGroupCallMemberRequest(BaseModel):
    """Join or leave request for an ongoing Main App event group call."""

    model_config = ConfigDict(populate_by_name=True, extra="forbid")

    group_session_id: str = Field(
        ..., alias="groupSessionId", min_length=4, max_length=96, pattern=r"^[a-zA-Z0-9:_-]+$"
    )
    reason: str | None = Field(default=None, max_length=80)


class ReportAccountCreateRequest(RequestModel):
    target_identifier: NonBlank = Field(max_length=120)
    reason: str = Field(min_length=10, max_length=2000)
    target_user_id: str | None = Field(default=None, max_length=64)
    incident_id: str | None = Field(default=None, max_length=64)


class ReportAccountUpdateRequest(RequestModel):
    status: Literal["Pending", "Investigating", "Dismissed", "Suspended", "Resolved", "Proceed", "Closed"] | None = None
    admin_response: str | None = Field(default=None, max_length=2000)
    resolution_note: str | None = Field(default=None, max_length=2000)
    recipient_role: Literal["reporter", "reported"] | None = None
    send_notification: bool = False
    dismissed_by_admin: bool | None = None


class ResponderDecisionRequest(RequestModel):
    responder_name: NonBlank | None = None
    note: str | None = None


class ResolveRequest(RequestModel):
    note: str | None = None


class CorrectionRequest(RequestModel):
    ai_category: Category | None = None
    urgency: Urgency | None = None
    reason: str | None = None

    @field_validator("reason")
    @classmethod
    def _blank_reason_is_absent(cls, value: str | None) -> str | None:
        if value is None:
            return None
        return value.strip() or None

    @model_validator(mode="after")
    def _require_a_change(self) -> CorrectionRequest:
        if self.ai_category is None and self.urgency is None:
            raise ValueError("A correction must change ai_category, urgency, or both.")
        return self


class OfferRequest(RequestModel):
    volunteer_ref: NonBlank | None = None
    volunteer_refs: list[NonBlank] | None = None
    note: str | None = None
    auto_match: bool = False


class SplitRequest(RequestModel):
    reason: str | None = None


class JitAuthRequest(RequestModel):
    password: str = Field(min_length=1, max_length=128)


class AdminFlowUpdateRequest(RequestModel):
    laya_enabled: bool | None = None
    laya_base_url: str | None = Field(default=None, max_length=500)
    laya_timeout_s: float | None = Field(default=None, ge=0.5, le=30.0)
    dbscan_auto_link: bool | None = None
    strict_admin_auth: bool | None = None
    remote_freeze: bool | None = None
    expected_version: int | None = Field(default=None, ge=1)


class LayaProbeRequest(RequestModel):
    url: str | None = Field(default=None, max_length=500)
    warmup: bool = False


class RemoteControlRequest(RequestModel):
    command: Literal[
        "freeze",
        "unfreeze",
        "enable_strict_admin",
        "disable_strict_admin",
        "probe_laya",
    ]
    target_url: str | None = Field(default=None, max_length=500)
    note: str | None = Field(default=None, max_length=300)


class StatusAdjustRequest(RequestModel):
    status: Literal["acknowledged", "broadcast", "offered", "accepted", "resolved", "cancelled"]
    reason: str | None = None

    @field_validator("reason")
    @classmethod
    def _clean_status_reason(cls, value: str | None) -> str | None:
        return None if value is None else (value.strip() or None)


class PurgeEventRequest(RequestModel):
    reason: str | None = None

    @field_validator("reason")
    @classmethod
    def _clean_purge_reason(cls, value: str | None) -> str | None:
        return None if value is None else (value.strip() or None)
