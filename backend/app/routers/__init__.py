from .accounts.admin_accounts_router import router as admin_accounts_router
from .accounts.auth_session_router import router as auth_session_router
from .accounts.calendar_history_router import router as calendar_history_router
from .accounts.encounters_router import router as encounters_router
from dummy.backend.app.routers.accounts.dummy_users_router import router as dummy_users_router
from .accounts.notifications_router import router as notifications_router
from .accounts.password_reset_router import router as password_reset_router
from .accounts.privacy_rights_router import router as privacy_rights_router
from .accounts.survey_router import router as survey_router
from .admin_security_router import router as admin_security_router
from .audit_router import router as audit_router
from .auth_profile_router import router as auth_profile_router
from .calls_router import router as calls_router
from .directory_router import router as directory_router
from .incidents import intake_router, resolution_router, volunteer_router
from .ops.broadcast_router import router as broadcast_router
from .ops.clusters_router import router as clusters_router
from .ops.geo_router import router as geo_router
from .ops.health_router import router as health_router
from .ops.media_router import router as media_router
from .ops.moderation_router import router as moderation_router
from .ops.presence_router import router as presence_router
from .ops.routing_router import router as routing_router
from .ops.triage_router import router as triage_router
from .runtime import RouterRuntime, bind_router_runtime
from .user_relations_router import router as user_relations_router

__all__ = [
    "RouterRuntime",
    "admin_accounts_router",
    "admin_security_router",
    "audit_router",
    "auth_profile_router",
    "auth_session_router",
    "bind_router_runtime",
    "broadcast_router",
    "calendar_history_router",
    "calls_router",
    "clusters_router",
    "directory_router",
    "dummy_users_router",
    "encounters_router",
    "geo_router",
    "health_router",
    "intake_router",
    "media_router",
    "moderation_router",
    "notifications_router",
    "password_reset_router",
    "presence_router",
    "privacy_rights_router",
    "resolution_router",
    "routing_router",
    "survey_router",
    "triage_router",
    "user_relations_router",
    "volunteer_router",
]
