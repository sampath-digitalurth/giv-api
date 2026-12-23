"""Errors of the notifications module. Raised in the worker, so not HTTP errors.

Each carries the template code only, never the values.
"""


class TemplateError(Exception):
    """A message cannot be turned into text. The relay records the class name as last_error."""

    def __init__(self, template_code: str) -> None:
        super().__init__(template_code)
        self.template_code = template_code


class TemplateNotFound(TemplateError):
    """No active template for this code, channel and locale."""


class TemplateRenderFailed(TemplateError):
    """The payload lacks a value the template needs, or the template is malformed."""
