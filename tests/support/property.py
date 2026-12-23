"""Hypothesis for the property and fuzz tests, or a skip where Windows blocks it.

Hypothesis loads a compiled part. Windows application control, such as Smart App Control,
can block that file on a developer PC. The test module is then skipped with the reason,
instead of stopping the whole run. Any other import error still fails. CI has no such
control, so there these tests always run.
"""

from typing import Final

import pytest

APP_CONTROL: Final = "Application Control policy has blocked this file"

try:
    import hypothesis
    from hypothesis import strategies as st
except ImportError as exc:
    if APP_CONTROL not in str(exc):
        raise
    pytest.skip(f"Windows blocked Hypothesis on this machine: {exc}", allow_module_level=True)

given = hypothesis.given

__all__ = ["given", "hypothesis", "st"]
