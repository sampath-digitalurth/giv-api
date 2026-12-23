"""Entry point `giv-api`: serve the API with uvicorn."""

import uvicorn

from giv.core.config import get_settings


def main() -> None:
    settings = get_settings()
    uvicorn.run(
        "giv.api.app:create_app",
        factory=True,
        host=settings.api_host,
        port=settings.api_port,
        access_log=False,  # giv.api.middleware writes a redacted access line instead
        log_config=None,  # giv.core.logging configures logging
        server_header=False,
    )


if __name__ == "__main__":
    main()
