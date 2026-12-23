"""The job registry: each job is complete, registered and documented (docs/architecture/worker.md)."""

import importlib
import inspect
import pkgutil
import re
from typing import Final

import pytest

import giv.worker.jobs
from giv.core.db import ServicePurpose
from giv.worker.jobs.base import JobSpec
from giv.worker.jobs.registry import ALL_JOBS, JOBS
from giv.worker.main import job_main
from tests.support.paths import DOCS

NOT_JOBS: Final = frozenset({"base", "registry"})
CRON_FIELD: Final = re.compile(r"[0-9*/,-]+")
RUNBOOK: Final = DOCS / "runbooks" / "jobs.md"

JOB_PARAMS: Final = [pytest.param(job, id=job.name) for job in ALL_JOBS]


def test_job_names_are_unique() -> None:
    names = [job.name for job in ALL_JOBS]
    assert len(names) == len(set(names))
    assert sorted(JOBS) == sorted(names)


@pytest.mark.parametrize("job", JOB_PARAMS)
def test_each_job_has_a_cron_schedule(job: JobSpec) -> None:
    fields = job.schedule.split()
    assert len(fields) == 5
    assert all(CRON_FIELD.fullmatch(field) for field in fields)


@pytest.mark.parametrize("job", JOB_PARAMS)
def test_each_job_names_its_service_purpose(job: JobSpec) -> None:
    assert isinstance(job.purpose, ServicePurpose)


@pytest.mark.parametrize("job", JOB_PARAMS)
def test_each_job_says_what_it_does_and_why_a_repeat_is_safe(job: JobSpec) -> None:
    assert job.description.strip() != ""
    assert job.repeat_safety.strip() != ""
    assert inspect.iscoroutinefunction(job.run)


def test_every_job_module_is_registered() -> None:
    names = [
        info.name
        for info in pkgutil.iter_modules(giv.worker.jobs.__path__)
        if info.name not in NOT_JOBS
    ]
    unregistered = [
        name
        for name in names
        if getattr(importlib.import_module(f"giv.worker.jobs.{name}"), "JOB", None) not in ALL_JOBS
    ]
    assert names != []
    assert unregistered == []


@pytest.mark.parametrize("job", JOB_PARAMS)
def test_each_job_has_a_runbook_section(job: JobSpec) -> None:
    headings = RUNBOOK.read_text(encoding="utf-8").splitlines()
    assert f"## {job.name}" in headings


def test_listing_the_jobs_needs_no_settings(capsys: pytest.CaptureFixture[str]) -> None:
    assert job_main(["--list"]) == 0
    lines = capsys.readouterr().out.splitlines()
    assert lines == [f"{job.name}\t{job.schedule}\t{job.description}" for job in JOBS.values()]


def test_no_job_name_lists_the_jobs(capsys: pytest.CaptureFixture[str]) -> None:
    assert job_main([]) == 0
    assert capsys.readouterr().out.splitlines() == [
        f"{job.name}\t{job.schedule}\t{job.description}" for job in JOBS.values()
    ]


def test_an_unknown_job_name_is_refused(capsys: pytest.CaptureFixture[str]) -> None:
    with pytest.raises(SystemExit) as caught:
        job_main(["no_such_job"])
    assert caught.value.code == 2
    assert "no_such_job" in capsys.readouterr().err
