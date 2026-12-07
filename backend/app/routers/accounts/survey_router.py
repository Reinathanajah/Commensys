"""In-App Survey (profession & adaptive interest matching) API endpoints."""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Body, Header, HTTPException
from fastapi.concurrency import run_in_threadpool

from backend.app import auth_service, presence_service, security
from backend.app.incident_workflow import STATUS_CANCELLED, STATUS_RESOLVED
from backend.app.matching import (
    AUTO_OFFER_THRESHOLD,
    dispatch_auto_survey_offers_for_ticket,
    extract_semantic_profile,
    has_exclusive_manual_offer,
    rank_candidates_for_ticket,
    score_ticket_against_profiles,
    score_ticket_for_user,
)
from backend.app.realtime.volunteer_queue import offered_volunteer_ids
from backend.app.schema_models import SurveyPreviewRequest, SurveySubmitRequest
from ..runtime import get_router_runtime
from .admin_accounts_router import broadcast_users_updated

router = APIRouter(tags=["survey"])

SUGGESTED_PROFESSIONS: tuple[str, ...] = (
    "Dokter",
    "Perawat / Medis",
    "Pemadam / SAR",
    "Teknisi Listrik / Sipil",
    "Keamanan / Satpam",
    "Psikolog / Konselor",
    "Relawan Umum",
)


def _survey_payload_from_record(survey: dict[str, Any]) -> dict[str, Any]:
    prof = str(survey.get("profession") or "")
    interest = str(survey.get("interest_text") or "")
    profile = survey.get("survey_profile") or (extract_semantic_profile(prof, interest) if (prof or interest) else {})
    return {
        "survey_completed": bool(survey.get("survey_completed", False)),
        "survey_completed_at": survey.get("survey_completed_at"),
        "profession": prof,
        "interest_text": interest,
        "offer_opt_in": bool(survey.get("offer_opt_in", True)),
        "survey_profile": profile,
        "suggested_professions": list(SUGGESTED_PROFESSIONS),
    }


@router.get("/api/auth/survey")
def get_my_survey(authorization: str | None = Header(default=None, alias="Authorization")) -> dict[str, Any]:
    get_router_runtime().ensure_store()
    actor = security.require_authenticated_actor(authorization)
    survey = auth_service.auth_service.get_user_survey(str(actor["id"]))
    return _survey_payload_from_record(survey)


@router.put("/api/auth/survey")
@router.post("/api/auth/survey")
async def submit_my_survey(
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _save() -> tuple[str, Any, dict[str, Any], dict[str, Any]]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        payload = rt.validate(SurveySubmitRequest, body)
        uid = str(actor["id"])
        updated_user, saved_survey = auth_service.auth_service.submit_user_survey(
            uid, profession=payload.profession, interest_text=payload.interest_text, offer_opt_in=payload.offer_opt_in
        )
        return uid, payload, updated_user, saved_survey

    uid, payload, updated_user, saved_survey = await run_in_threadpool(_save)
    await broadcast_users_updated("survey_updated", uid)
    store = rt.store_map or {}

    def _collect_matches() -> tuple[int, list[str]]:
        actor_survey = {
            **updated_user,
            "profession": saved_survey.get("profession"),
            "interest_text": saved_survey.get("interest_text"),
            "survey_profile": saved_survey.get("survey_profile"),
        }
        rec, offer_tids = 0, []
        for t in list(store.values()):
            if t.get("deduplicated_into") or t.get("status") in {STATUS_RESOLVED, STATUS_CANCELLED}:
                continue
            if t.get("reporter_ref") != uid and score_ticket_for_user(t, actor_survey).get("recommended"):
                rec += 1
            if payload.offer_opt_in and not has_exclusive_manual_offer(t, offered_volunteer_ids(t)):
                offer_tids.append(str(t["id"]))
        return rec, offer_tids

    rec_count, offer_tids = await run_in_threadpool(_collect_matches)
    newly_offered: list[str] = []
    if rt.commit_incident is not None:
        for tid in offer_tids:
            added = await dispatch_auto_survey_offers_for_ticket(
                tid,
                store=store,
                commit_fn=rt.commit_incident,
                record_fn=rt.record_audit,
                broadcaster=rt.broadcaster,
                min_score=AUTO_OFFER_THRESHOLD,
            )
            if uid in added:
                newly_offered.append(tid)
    return {
        "status": "survey_saved",
        "user": updated_user,
        "survey": _survey_payload_from_record(saved_survey),
        "newly_offered_ticket_ids": newly_offered,
        "newly_recommended_count": rec_count,
    }


@router.post("/api/auth/survey/preview")
def preview_survey_analysis(
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    security.require_authenticated_actor(authorization)
    payload = rt.validate(SurveyPreviewRequest, body)
    profile = extract_semantic_profile(payload.profession, payload.interest_text)
    out: dict[str, Any] = {"survey_profile": profile, "detected_labels": profile.get("detected_labels") or []}
    if payload.sample_title or payload.sample_description:
        sample = {
            "title": payload.sample_title or "",
            "description": payload.sample_description or "",
            "category": payload.sample_category,
        }
        out["sample_match"] = score_ticket_against_profiles(sample, [profile])[0]
    return out


@router.get("/api/incidents/{ticket_id}/recommended-responders")
def get_recommended_responders(
    ticket_id: str,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    rt.ensure_store()
    security.require_authenticated_actor(authorization)
    ticket = rt.get_incident(ticket_id)
    if ticket is None:
        raise HTTPException(status_code=404, detail="Incident not found.")
    responders = auth_service.auth_service.list_survey_responders()
    raw_presence = getattr(presence_service.presence_service, "_by_user", None)
    ranked = rank_candidates_for_ticket(ticket, responders, presence_by_user=raw_presence)
    return {"incident_id": ticket_id, "candidates": ranked}
