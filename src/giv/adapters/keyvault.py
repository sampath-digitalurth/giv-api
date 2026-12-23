"""Reading secrets (ADR-0010).

In the cloud, Container Apps injects Key Vault secrets as GIV_* environment variables, so
settings rarely need this. Use KeyVaultSecretSource only for a secret that must be read
at run time, such as a newly rotated link key.
"""

import os
from collections.abc import Mapping
from typing import Any, Protocol

from pydantic import SecretStr


class SecretSource(Protocol):
    async def get(self, name: str) -> SecretStr | None: ...


class EnvSecretSource:
    """Secrets from environment variables: GIV_<NAME> with dashes as underscores."""

    async def get(self, name: str) -> SecretStr | None:
        value = os.environ.get("GIV_" + name.upper().replace("-", "_"))
        return SecretStr(value) if value else None


class FakeSecretSource:
    def __init__(self, values: Mapping[str, str]) -> None:
        self._values = dict(values)

    async def get(self, name: str) -> SecretStr | None:
        value = self._values.get(name)
        return SecretStr(value) if value is not None else None


class KeyVaultSecretSource:
    """Secrets from Azure Key Vault through the managed identity. Unchecked against a live vault."""

    def __init__(self, vault_url: str, credential: Any) -> None:
        from azure.keyvault.secrets.aio import SecretClient

        self._client = SecretClient(vault_url=vault_url, credential=credential)

    async def get(self, name: str) -> SecretStr | None:
        from azure.core.exceptions import ResourceNotFoundError

        try:
            secret = await self._client.get_secret(name)
        except ResourceNotFoundError:
            return None
        return SecretStr(secret.value) if secret.value else None

    async def close(self) -> None:
        await self._client.close()
