"""Feature modules, one per area of the product. Each has the same files:

    router.py      HTTP only: parse, call the service, shape the reply
    schemas.py     request and response bodies (ApiModel)
    service.py     the rules; one transaction per use case
    repository.py  SQL; returns plain records
    models.py      mappings of the team's tables this module owns
    errors.py      the module's own error codes
    public.py      the only file other modules may import
    AGENTS.md      the module's rules for coding agents (CLAUDE.md points to it)

`uv run poe new-module <name> --prefix <PREFIX>` creates the set.
"""
