"""One-way widget notification chatbox message builder & O(1) Redis/fallback watermark."""

from .admin_events import (
    build_admin_chatbox_messages,
    build_recommended_chat_message,
    format_app_category_name,
    record_admin_notification_event,
)
from .notif_queue import (
    get_user_notification_seq,
    push_user_notification_atomic,
    purge_user_notification_queue,
    read_user_notification_queue,
)
from .one_way_messages import (
    SYSTEM_AVATAR_ASSET,
    build_one_way_chat_messages,
    compute_notification_watermark,
    enrich_notification_feed_with_chatbox,
)
from .realtime_dispatch import (
    dispatch_admin_event_widget_notifications,
    dispatch_terminal_widget_notifications,
    dispatch_volunteer_realtime_notification,
)
from .user_events import build_volunteer_chat_message, record_volunteer_abandon_event, record_volunteer_action_event
from .watermark_store import (
    build_ws_frame_public_meta,
    clear_notification_watermarks,
    format_elapsed_duration,
    format_local_timestamp,
    format_published_no_wib,
    get_seen_notification_watermark,
    lookup_public_user_meta,
    purge_user_notification_watermark,
    set_seen_notification_watermark,
)

__all__ = [
    "SYSTEM_AVATAR_ASSET",
    "build_admin_chatbox_messages",
    "build_one_way_chat_messages",
    "build_recommended_chat_message",
    "build_volunteer_chat_message",
    "build_ws_frame_public_meta",
    "clear_notification_watermarks",
    "compute_notification_watermark",
    "dispatch_admin_event_widget_notifications",
    "dispatch_terminal_widget_notifications",
    "dispatch_volunteer_realtime_notification",
    "enrich_notification_feed_with_chatbox",
    "format_app_category_name",
    "format_elapsed_duration",
    "format_local_timestamp",
    "format_published_no_wib",
    "get_seen_notification_watermark",
    "get_user_notification_seq",
    "lookup_public_user_meta",
    "purge_user_notification_queue",
    "purge_user_notification_watermark",
    "push_user_notification_atomic",
    "read_user_notification_queue",
    "record_admin_notification_event",
    "record_volunteer_abandon_event",
    "record_volunteer_action_event",
    "set_seen_notification_watermark",
]
