"""Notifications: message templates and how a queued message becomes an email (NOT-05).

Modules queue messages with giv.core.outbox.enqueue_email in their own transaction; the
worker (giv.worker.relay) sends them and calls render_email from this module's public.py.
"""
