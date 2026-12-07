"""Runtime settings loaded from environment and layered .env files.

Precedence order (lowest -> highest):
  defaults < .env < .env.local < .local/env.local < process environment variables.
"""

from __future__ import annotations

from functools import lru_cache
from pathlib import Path

from pydantic import SecretStr
from pydantic_settings import BaseSettings, SettingsConfigDict

_REPOSITORY_ROOT = Path(__file__).resolve().parents[2]


class Settings(BaseSettings):
    """Typed application settings backed by SecretStr for sensitive fields."""

    model_config = SettingsConfigDict(
        env_file=(
            _REPOSITORY_ROOT / ".env",
            _REPOSITORY_ROOT / ".env.local",
            _REPOSITORY_ROOT / ".local" / "env.local",
        ),
        env_file_encoding="utf-8",
        extra="ignore",
        case_sensitive=False,
    )

    laya_base_url: str = ""
    laya_api_key: SecretStr = SecretStr("")
    laya_timeout_s: float = 12.0
    laya_warmup_timeout_s: float = 35.0
    laya_classify_path: str = "/v1/systemone"
    laya_batch_path: str = "/v1/systemone/batch"
    laya_checkpoint: str = ""
    laya_warmup_on_startup: bool = False
    stt_base_url: str = ""
    stt_api_key: SecretStr = SecretStr("")
    stt_timeout_s: float = 2.5
    hitl_block_offer_while_pending: bool = False
    osrm_base_url: str = ""
    osrm_motorcycle_url: str = ""
    osrm_foot_url: str = ""
    osrm_auto_probe_local: bool = True
    osrm_allow_public_fallback: bool = False
    osrm_profile: str = "driving"
    osrm_timeout_s: float = 4.0
    enable_telemetry_simulation: bool = False
    tomtom_api_key: SecretStr = SecretStr("")
    tomtom_timeout_s: float = 1.8
    route_cache_ttl_s: int = 90
    arrival_radius_m: float = 25.0
    broadcast_radius_m: float = 5000.0
    broadcast_strict_location: bool = False
    serve_public_web: bool = True
    serve_docs_on_public: bool = False
    dbscan_auto_link: bool = True
    dbscan_eps_meters: float = 150.0
    dbscan_window_minutes: int = 30
    dbscan_min_samples: int = 2

    seed_reporter_id: str = ""
    seed_reporter_username: str = ""
    seed_reporter_display_name: str = ""
    seed_reporter_password: SecretStr = SecretStr("")
    seed_reporter_phone: str = ""
    seed_reporter_email: str = ""
    seed_reporter_aliases: str = ""

    seed_volunteer_id: str = ""
    seed_volunteer_username: str = ""
    seed_volunteer_display_name: str = ""
    seed_volunteer_password: SecretStr = SecretStr("")
    seed_volunteer_phone: str = ""
    seed_volunteer_email: str = ""
    seed_volunteer_aliases: str = ""

    seed_admin_display_name: str = ""
    seed_admin_password: SecretStr = SecretStr("")

    redis_url: SecretStr = SecretStr("")
    upstash_redis_rest_url: str = ""
    upstash_redis_rest_token: SecretStr = SecretStr("")
    redis_api_key: SecretStr = SecretStr("")
    redis_command_timeout_s: float = 0.4
    redis_force_live: bool = False

    email_auth_enabled: bool = False
    resend_api_key: SecretStr = SecretStr("")
    email_from: str = "Commensys Security <no-reply@commensys.my.id>"
    public_web_origin: str = ""
    otp_ttl_seconds: int = 60
    otp_dev_hint_enabled: bool = True
    auth_login_email_otp: bool = False

    media_retention_hours: int = 168
    media_storage_backend: str = "auto"
    max_incident_media_files: int = 5
    max_incident_media_total_bytes: int = 10 * 1024 * 1024
    max_video_bytes: int = 10 * 1024 * 1024
    r2_local_cache_bytes_max: int = 52_428_800
    audit_archive_days: int = 7
    audit_archive_dir: str = ""
    triage_sweep_interval_s: float = 30.0
    redis_pubsub_enabled: bool = True
    cloudflare_origin_verify_secret: SecretStr = SecretStr("")
    cloudflare_api_token: SecretStr = SecretStr("")
    database_url: SecretStr = SecretStr("")
    neon_api_key: SecretStr = SecretStr("")
    r2_api_endpoint: str = ""
    r2_account_id: str = ""
    r2_bucket_name: str = ""
    r2_access_key_id: SecretStr = SecretStr("")
    r2_secret_access_key: SecretStr = SecretStr("")
    locationiq_api_key: SecretStr = SecretStr("")
    geoapify_api_key: SecretStr = SecretStr("")
    nominatim_base_url: str = "https://nominatim.openstreetmap.org"
    nominatim_user_agent: str = "CommensysEmergencyCAD/1.0 (+contact@commensys.my.id)"
    geo_reverse_cache_ttl_s: int = 604800
    webrtc_stun_urls: str = "stun:stun.l.google.com:19302,stun:stun1.l.google.com:19302"
    webrtc_turn_urls: str = ""
    webrtc_turn_username: str = ""
    webrtc_turn_credential: SecretStr = SecretStr("")
    livekit_url: str = ""
    livekit_api_key: SecretStr = SecretStr("")
    livekit_api_secret: SecretStr = SecretStr("")

    postgres_host: str = "127.0.0.1"
    postgres_port: int = 5432
    postgres_db: str = "commencys"
    postgres_app_user: str = "commencys_app"
    postgres_app_password: SecretStr = SecretStr("")
    postgres_sslmode: str = "prefer"
    postgres_connect_timeout_s: int = 5

    state_backend: str = "sqlite"
    state_path: str = ""
    app_env: str = "development"

    auth_jwt_secret: SecretStr = SecretStr("commencys-local-dev-jwt-secret-change-in-prod")
    auth_jwt_key_id: str = "v1"
    auth_jwt_previous_secret: SecretStr = SecretStr("")
    auth_jwt_previous_key_id: str = ""
    auth_jwt_ttl_s: int = 86400
    media_dir: str = ""

    privacy_policy_version: str = "2026-04-v1"
    terms_version: str = "2026-04-v1"
    require_registration_consent: bool = False
    account_deletion_cooldown_days: int = 7
    presence_retention_hours: int = 24
    dpo_contact_email: str = "privacy@commensys.my.id"

    strict_admin_auth: bool = False
    trusted_proxies: str = "127.0.0.1,::1,localhost,testclient,10.0.0.0/8,100.64.0.0/10,172.16.0.0/12"
    admin_loopback_host: str = "127.0.0.1"
    admin_loopback_port: int = 1880
    admin_credential_secret: SecretStr = SecretStr("commencys-local-nodered-cred-secret-change-in-prod")
    jit_ttl_s: int = 900

    cors_origins: str = (
        "https://api.commensys.my.id,https://commensys.my.id,"
        "http://localhost:8000,http://127.0.0.1:8000,"
        "http://localhost:1880,http://127.0.0.1:1880,"
        "http://localhost:8080,http://127.0.0.1:8080,"
        "http://localhost:8082,http://127.0.0.1:8082,"
        "http://localhost:8083,http://127.0.0.1:8083"
    )

    @property
    def is_production_env(self) -> bool:
        return self.app_env.strip().lower() in {"prod", "production"}

    @property
    def resolved_cors_origins(self) -> list[str]:
        return [origin.strip() for origin in self.cors_origins.split(",") if origin.strip()]

    @property
    def resolved_trusted_proxies(self) -> set[str]:
        return {proxy.strip().lower() for proxy in self.trusted_proxies.split(",") if proxy.strip()}

    @property
    def is_database_configured(self) -> bool:
        return bool(self.database_url.get_secret_value().strip() or self.postgres_app_password.get_secret_value())

    @property
    def is_redis_configured(self) -> bool:
        return bool(
            self.redis_url.get_secret_value().strip()
            or (self.upstash_redis_rest_url.strip() and self.upstash_redis_rest_token.get_secret_value().strip())
        )

    @property
    def is_r2_configured(self) -> bool:
        return bool(
            self.r2_api_endpoint.strip()
            and self.r2_bucket_name.strip()
            and self.r2_access_key_id.get_secret_value().strip()
            and self.r2_secret_access_key.get_secret_value().strip()
        )

    @property
    def is_livekit_configured(self) -> bool:
        return bool(
            self.livekit_url.strip()
            and self.livekit_api_key.get_secret_value().strip()
            and self.livekit_api_secret.get_secret_value().strip()
        )

    @property
    def resolved_media_storage_backend(self) -> str:
        mode = self.media_storage_backend.strip().lower()
        if mode == "local_db":
            return "local_db"
        if self.is_r2_configured and mode in {"auto", "cloudflare_r2", "r2"}:
            return "cloudflare_r2"
        return "local_db"

    @property
    def resolved_state_backend(self) -> str:
        backend = self.state_backend.strip().lower()
        if backend not in {"sqlite", "postgres"}:
            raise ValueError(f"STATE_BACKEND must be 'sqlite' or 'postgres', got {self.state_backend!r}.")
        return backend

    @property
    def resolved_media_dir(self) -> Path:
        if self.media_dir.strip():
            return Path(self.media_dir.strip())
        return _REPOSITORY_ROOT / ".local" / "media"

    @property
    def resolved_audit_archive_dir(self) -> Path:
        if self.audit_archive_dir.strip():
            return Path(self.audit_archive_dir.strip())
        return _REPOSITORY_ROOT / ".local" / "audit_archive"

    def app_database_url(self) -> str:
        direct = self.database_url.get_secret_value().strip()
        if direct:
            return direct
        return (
            f"host={self.postgres_host} port={self.postgres_port} dbname={self.postgres_db} "
            f"user={self.postgres_app_user} "
            f"password={self.postgres_app_password.get_secret_value()} "
            f"sslmode={self.postgres_sslmode} "
            f"connect_timeout={self.postgres_connect_timeout_s}"
        )


@lru_cache
def get_settings() -> Settings:
    return Settings()
