# Mutu triase yang diuji di sini dihasilkan aturan kata kunci lokal, bukan model terlatih:
# Laya tidak pernah dijalankan. Kasus uji bukan bukti bahwa model sudah tersedia.
#
# Pencarian laporan terkait tidak diuji perilakunya di sini. Ambang kedekatan spasial dan
# temporal belum ditetapkan, jadi `cluster()` sengaja kosong; kasus ujinya menyusul bersama
# parameternya.
import asyncio
import math

# Fungsi diimpor langsung dari modul agar tiap kasus menguji satu perilaku.
from backend.app.triage.ai_pipeline import classify, cluster, haversine_m, heuristic_scores, infer_urgency


def test_keyword_scores_match_words_not_substrings():
    assert heuristic_scores("terapi berlangsung")['fire'] == 0.0
    assert heuristic_scores("api terlihat")['fire'] > 0.0


def test_rule_urgency_only_escalates_and_never_downgrades():
    escalated = infer_urgency("orang tidak sadar", "medical", "P3")
    already_critical = infer_urgency("laporan biasa", "other", "P1")

    assert escalated == {"suggested": "P1", "confidence": 0.8, "escalate": True}
    assert already_critical == {"suggested": "P1", "confidence": 0.5, "escalate": False}


def test_sos_keeps_p1_and_does_not_invent_incident_type():
    ticket = {
        "title": "SOS",
        "description": "One-tap SOS",
        "category": "sos",
        "urgency": "P1",
        "urgency_source": "sos_default_pending_triage",
    }

    result = asyncio.run(classify(ticket))

    assert result["urgency"] == "P1"
    assert result["ai_category"] is None
    assert result["ai_confidence"] is None
    assert result["ai_suggested_urgency"] == "P1"
    assert result["needs_review"] is True


def test_sos_non_binding_even_when_live_systemone_returns_200(monkeypatch):
    from pathlib import Path
    import sys

    from backend.app import config

    laya_parent = str(Path(__file__).resolve().parent)
    if laya_parent not in sys.path:
        sys.path.insert(0, laya_parent)
    from laya_triage.conftest import (
        assert_systemone_request, make_systemone_response, start_mock_laya_server,
    )

    def _live_sos(path: str, body: dict, _hdrs: dict):
        assert_systemone_request(path, body)
        return 200, make_systemone_response("fire", confidence=0.96, rationale="Kebakaran di lab lantai 2")

    srv, laya_url = start_mock_laya_server(_live_sos)
    try:
        monkeypatch.setenv("LAYA_BASE_URL", laya_url)
        config.get_settings.cache_clear()
        result = asyncio.run(classify({
            "title": "SOS", "description": "Tolong", "category": "sos", "urgency": "P1",
        }))
        assert result["urgency"] == "P1"
        assert result["ai_category"] is None
        assert result["ai_suggested_urgency"] == "P1"
        assert result["needs_review"] is True
        assert result["ai_provider"] == "laya_private"
    finally:
        srv.shutdown()
        config.get_settings.cache_clear()


def test_low_rule_score_routes_report_for_human_review():
    ticket = {
        "title": "Unclear report",
        "description": "words without known keywords",
        "category": "other",
        "urgency": "P3",
    }

    result = asyncio.run(classify(ticket))

    assert result["ai_category"] == "other"
    assert result["ai_confidence"] == 0.05
    assert result["needs_review"] is True


def test_distance_rejects_non_finite_and_out_of_range_coordinates():
    for coordinates in (
        (math.nan, 0, 0, 0),
        (math.inf, 0, 0, 0),
        (91, 0, 0, 0),
        (0, 181, 0, 0),
    ):
        try:
            haversine_m(*coordinates)
        except ValueError:
            pass
        else:
            raise AssertionError(f"invalid coordinates accepted: {coordinates}")


def test_related_report_linking_clusters_spatiotemporal_peers_only():
    from datetime import datetime, timedelta, timezone

    now = datetime.now(timezone.utc)
    iso_recent = (now - timedelta(minutes=3)).isoformat()
    iso_old = (now - timedelta(minutes=75)).isoformat()
    target = {
        "id": "new",
        "category": "fire",
        "status": "open",
        "latitude": -6.3610,
        "longitude": 106.8270,
        "created_at": iso_recent,
    }
    candidates = [
        {"id": "near-same", "category": "fire", "status": "acknowledged", "latitude": -6.3613, "longitude": 106.8273, "created_at": iso_recent},
        {"id": "far-same", "category": "fire", "status": "acknowledged", "latitude": -6.3750, "longitude": 106.8270, "created_at": iso_recent},
        {"id": "old-same", "category": "fire", "status": "acknowledged", "latitude": -6.3611, "longitude": 106.8271, "created_at": iso_old},
        {"id": "diff-cat", "category": "medical", "status": "acknowledged", "latitude": -6.3611, "longitude": 106.8271, "created_at": iso_recent},
    ]
    links = asyncio.run(cluster(target, candidates))
    assert links == ["near-same"]
