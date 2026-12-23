"""Outside services behind small interfaces: email, push and Key Vault.

Each adapter has a fake for tests and local runs. Only the worker uses the email and push
adapters (import-linter keeps them out of giv.api); modules never import adapters.
"""
