"""Entry points: `giv-worker` runs the outbox relay; `giv-job <name>` runs one scheduled job."""

import argparse
import asyncio
import os
import secrets
import signal
import socket
import sys
from collections.abc import Sequence

from giv.adapters.email import AcsEmailSender, EmailSender, FakeEmailSender
from giv.core.config import Settings, get_settings
from giv.core.crypto import LinkCipher
from giv.core.db import Database
from giv.core.logging import bind_request_context, configure_logging, get_logger
from giv.core.tracing import configure_tracing
from giv.worker.jobs.base import JobContext, JobSpec
from giv.worker.jobs.registry import JOBS
from giv.worker.relay import OutboxRelay

log = get_logger(__name__)


def main() -> int:
    settings = get_settings()
    configure_logging(settings)
    configure_tracing(settings, service_name="giv-worker")
    return asyncio.run(_run_relay(settings))


def job_main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="giv-job", description="Run one scheduled job once.")
    parser.add_argument("name", nargs="?", choices=sorted(JOBS), help="the job to run")
    parser.add_argument("--list", action="store_true", help="list the jobs and exit")
    args = parser.parse_args(argv)
    if args.list or args.name is None:
        for job in JOBS.values():
            sys.stdout.write(f"{job.name}\t{job.schedule}\t{job.description}\n")
        return 0
    settings = get_settings()
    configure_logging(settings)
    configure_tracing(settings, service_name="giv-job")
    return asyncio.run(_run_job(JOBS[args.name], settings))


def build_email_sender(settings: Settings) -> EmailSender:
    if settings.email_backend == "fake":
        return FakeEmailSender()
    if settings.acs_endpoint is None or settings.email_sender_address is None:
        msg = "The acs backend needs GIV_ACS_ENDPOINT and GIV_EMAIL_SENDER_ADDRESS"
        raise RuntimeError(msg)
    from azure.identity.aio import DefaultAzureCredential

    return AcsEmailSender(
        endpoint=settings.acs_endpoint,
        sender_address=settings.email_sender_address,
        credential=DefaultAzureCredential(),
    )


async def _run_relay(settings: Settings) -> int:
    database = Database(settings)
    sender = build_email_sender(settings)
    cipher = (
        LinkCipher.from_setting(settings.link_keys.get_secret_value())
        if settings.link_keys is not None
        else None
    )
    relay = OutboxRelay(
        database,
        sender,
        worker_id=f"{socket.gethostname()}:{os.getpid()}",
        cipher=cipher,
        batch_size=settings.outbox_batch_size,
        lock_timeout_minutes=settings.outbox_lock_timeout_minutes,
        poll_seconds=settings.outbox_poll_seconds,
    )
    stop = asyncio.Event()
    _stop_on_signals(stop)
    try:
        await relay.run(stop)
    finally:
        await sender.close()
        await database.dispose()
    return 0


async def _run_job(job: JobSpec, settings: Settings) -> int:
    database = Database(settings)
    bind_request_context(f"job-{job.name}-{secrets.token_hex(4)}")
    try:
        await job.run(JobContext(db=database, settings=settings))
    except Exception as exc:
        log.error("job_failed", job=job.name, exc_info=exc)
        return 1
    finally:
        await database.dispose()
    log.info("job_finished", job=job.name)
    return 0


def _stop_on_signals(stop: asyncio.Event) -> None:
    loop = asyncio.get_running_loop()
    for sig in (signal.SIGINT, signal.SIGTERM):
        try:
            loop.add_signal_handler(sig, stop.set)
        except NotImplementedError, RuntimeError:
            # Windows: the event loop has no signal handlers; fall back to the signal module.
            signal.signal(sig, lambda *_: loop.call_soon_threadsafe(stop.set))
