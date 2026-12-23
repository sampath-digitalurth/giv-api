"""Allowed values (habit): the database's CHECK lists decide them; these StrEnums copy them.

tests/contract/test_schema_contract.py compares each enum in CHECK_SOURCES with its CHECK
constraint, and each enum in REFERENCE_ROWS with its reference table, so a copy cannot
drift from the team's SQL.
"""

from enum import StrEnum
from typing import Final


class UserStatus(StrEnum):
    ACTIVE = "active"
    SUSPENDED = "suspended"
    DELETION_PENDING = "deletion_pending"
    DELETED = "deleted"


class Platform(StrEnum):
    IOS = "ios"
    ANDROID = "android"
    WEB = "web"


class MembershipStatus(StrEnum):
    ACTIVE = "active"
    SUSPENDED = "suspended"
    LEFT = "left"
    REMOVED = "removed"


class CircleStatus(StrEnum):
    """Archived circles are hidden from every circle query (A4)."""

    ACTIVE = "active"
    ARCHIVED = "archived"


class PermissionEffect(StrEnum):
    ALLOW = "allow"
    DENY = "deny"


class InvitationStatus(StrEnum):
    PENDING = "pending"
    ACCEPTED = "accepted"
    DECLINED = "declined"
    EXPIRED = "expired"
    REVOKED = "revoked"


class NotificationChannel(StrEnum):
    PUSH = "push"
    EMAIL = "email"
    SMS = "sms"
    IN_APP = "in_app"


class OutboxStatus(StrEnum):
    PENDING = "pending"
    PROCESSING = "processing"
    SENT = "sent"
    FAILED = "failed"
    CANCELLED = "cancelled"
    SUPPRESSED = "suppressed"


class DeliveryProvider(StrEnum):
    APNS = "apns"
    FCM = "fcm"
    ACS_EMAIL = "acs_email"
    ACS_SMS = "acs_sms"
    IN_APP = "in_app"


class DeliveryStatus(StrEnum):
    ACCEPTED = "accepted"
    DELIVERED = "delivered"
    BOUNCED = "bounced"
    REJECTED = "rejected"
    TOKEN_INVALID = "token_invalid"  # noqa: S105 - a push delivery status, not a secret
    ERROR = "error"


class AuditAction(StrEnum):
    READ = "read"
    LIST = "list"
    CREATE = "create"
    UPDATE = "update"
    DELETE = "delete"
    EXPORT = "export"
    SHARE = "share"
    LOGIN = "login"
    PERMISSION_CHANGE = "permission_change"
    CONSENT_CHANGE = "consent_change"


class ActorKind(StrEnum):
    USER = "user"
    SERVICE = "service"
    STAFF = "staff"
    SYSTEM = "system"


class ConsentType(StrEnum):
    TERMS = "terms"
    PRIVACY_POLICY = "privacy_policy"
    AI_DATA_USE = "ai_data_use"
    SAM_MEMORY = "sam_memory"
    JOURNAL_SHARED_WITH_SAM = "journal_shared_with_sam"
    VOICE_INPUT = "voice_input"
    HEALTH_DATA_SHARING = "health_data_sharing"
    CLINICIAN_SHARING = "clinician_sharing"
    COMMUNITY_GUIDELINES = "community_guidelines"
    MARKETING = "marketing"


class LastViewedProfile(StrEnum):
    SELF = "self"
    RECIPIENT = "recipient"


class RoleCode(StrEnum):
    """Rows of giv.circle_roles: roles are data, so this copy is checked against the table."""

    PRIMARY_CAREGIVER = "primary_caregiver"
    SECONDARY_CAREGIVER = "secondary_caregiver"
    TERTIARY_CAREGIVER = "tertiary_caregiver"
    CARE_RECIPIENT = "care_recipient"
    CLINICIAN = "clinician"
    AIDE = "aide"


CHECK_SOURCES: Final[dict[type[StrEnum], tuple[tuple[str, str], ...]]] = {
    UserStatus: (("users", "status"),),
    Platform: (("user_devices", "platform"),),
    MembershipStatus: (("circle_memberships", "status"),),
    CircleStatus: (("care_circles", "status"),),
    PermissionEffect: (("membership_permissions", "effect"),),
    InvitationStatus: (("circle_invitations", "status"),),
    NotificationChannel: (
        ("notification_outbox", "channel"),
        ("notification_templates", "channel"),
    ),
    OutboxStatus: (("notification_outbox", "status"),),
    DeliveryProvider: (("notification_deliveries", "provider"),),
    DeliveryStatus: (("notification_deliveries", "status"),),
    AuditAction: (("audit_log", "action"),),
    ActorKind: (("audit_log", "actor_kind"),),
    ConsentType: (("consent_records", "consent_type"),),
    LastViewedProfile: (("user_settings", "last_viewed_profile"),),
}
"""Enum -> (table, column) pairs in schema giv whose CHECK list it copies."""

REFERENCE_ROWS: Final[dict[type[StrEnum], tuple[str, str]]] = {
    RoleCode: ("circle_roles", "code"),
}
"""Enum -> (table, key column) of reference rows it copies."""
