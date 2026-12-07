"""Normalized user survey persistence & responder lookup helpers mixed into AuthService."""

from __future__ import annotations

from datetime import datetime, UTC
from typing import Any
from collections.abc import Mapping

from fastapi import HTTPException

from backend.app.cache import invalidate_hot_caches
from backend.app.matching.concept_ontology import extract_semantic_profile


def default_survey_record(user_id: str) -> dict[str, Any]:
    return {
        "user_id": user_id,
        "profession": "",
        "interest_text": "",
        "survey_completed": False,
        "survey_completed_at": None,
        "survey_profile": {},
        "offer_opt_in": True,
        "updated_at": None,
    }


def build_survey_record(
    user_id: str,
    *,
    profession: str,
    interest_text: str,
    offer_opt_in: bool = True,
    existing: Mapping[str, Any] | None = None,
) -> dict[str, Any]:
    clean_prof = " ".join(profession.split()).strip()[:80]
    clean_int = " ".join(interest_text.split()).strip()[:400]
    profile = extract_semantic_profile(clean_prof, clean_int)
    now_iso = datetime.now(UTC).isoformat()
    completed = bool(clean_prof and clean_int)
    prev_completed_at = existing.get("survey_completed_at") if existing else None
    return {
        "user_id": user_id,
        "profession": clean_prof,
        "interest_text": clean_int,
        "survey_completed": completed,
        "survey_completed_at": (prev_completed_at or now_iso) if completed else None,
        "survey_profile": profile,
        "offer_opt_in": bool(offer_opt_in),
        "updated_at": now_iso,
    }


class SurveyServiceMixin:
    """In-App Survey persistence & responder matching enumeration."""

    _lock: Any
    _users_by_id: dict[str, dict[str, Any]]
    _surveys_by_user: dict[str, dict[str, Any]]
    _store_ref: Any

    def _hydrate_surveys(self, store: Any | None) -> None:
        self._surveys_by_user.clear()
        if store is None or not hasattr(store, "load_user_surveys"):
            return
        for row in store.load_user_surveys():
            uid = str(row.get("user_id") or "")
            if uid:
                self._surveys_by_user[uid] = dict(row)

    def get_user_survey(self, user_id: str) -> dict[str, Any]:
        with self._lock:
            row = self._surveys_by_user.get(user_id)
            return dict(row) if row is not None else default_survey_record(user_id)

    def get_user_with_survey(self, user_id: str) -> dict[str, Any] | None:
        with self._lock:
            user = self._users_by_id.get(user_id)
            if user is None:
                return None
            survey = self._surveys_by_user.get(user_id) or default_survey_record(user_id)
            return {
                **user,
                "profession": survey.get("profession") or "",
                "interest_text": survey.get("interest_text") or "",
                "survey_completed": bool(survey.get("survey_completed", False)),
                "survey_completed_at": survey.get("survey_completed_at"),
                "survey_profile": dict(survey.get("survey_profile") or {}),
                "survey_offer_opt_in": bool(survey.get("offer_opt_in", True)),
                "survey_updated_at": survey.get("updated_at"),
            }

    def submit_user_survey(
        self,
        user_id: str,
        *,
        profession: str,
        interest_text: str,
        offer_opt_in: bool = True,
    ) -> tuple[dict[str, Any], dict[str, Any]]:
        with self._lock:
            user = self._users_by_id.get(user_id)
            if user is None:
                raise HTTPException(status_code=404, detail="User not found.")
            record = build_survey_record(
                user_id,
                profession=profession,
                interest_text=interest_text,
                offer_opt_in=offer_opt_in,
                existing=self._surveys_by_user.get(user_id),
            )
            self._surveys_by_user[user_id] = record
            store = self._store_ref
            snap = dict(user)
        if store is not None and hasattr(store, "upsert_user_survey"):
            store.upsert_user_survey(record)
        invalidate_hot_caches()
        return self._persist_and_public(None, snap), dict(record)  # type: ignore[attr-defined]

    def list_survey_responders(self) -> list[dict[str, Any]]:
        with self._lock:
            out: list[dict[str, Any]] = []
            for uid, survey in self._surveys_by_user.items():
                user = self._users_by_id.get(uid)
                if user is None or not bool(user.get("verified", False)):
                    continue
                if not bool(survey.get("survey_completed", False)) or not bool(survey.get("offer_opt_in", True)):
                    continue
                if not (str(survey.get("profession") or "").strip() or str(survey.get("interest_text") or "").strip()):
                    continue
                out.append(
                    {
                        **user,
                        "profession": survey.get("profession") or "",
                        "interest_text": survey.get("interest_text") or "",
                        "survey_completed": True,
                        "survey_completed_at": survey.get("survey_completed_at"),
                        "survey_profile": dict(survey.get("survey_profile") or {}),
                        "survey_offer_opt_in": bool(survey.get("offer_opt_in", True)),
                        "survey_updated_at": survey.get("updated_at"),
                    }
                )
            return out
