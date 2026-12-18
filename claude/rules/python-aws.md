---
paths:
  - "**/*.py"
  - "**/requirements*.txt"
  - "**/pyproject.toml"
---

# Python & AWS

## Python
- Use type hints on all public functions; target Python 3.10+ unless the project specifies otherwise.
- Follow PEP 8, prefer `pathlib` over `os.path`, and keep functions small and focused.
- Prefer the standard library and existing project dependencies over adding new ones.
- Never hardcode credentials, account IDs, or environment-specific region values.

## Testing
- Write tests with `pytest`; use fixtures and parametrization where they add clarity.
- Cover happy paths, edge cases, and error handling; prefer meaningful tests over chasing a coverage number.
- Mock AWS calls (moto or botocore `Stubber`) in unit tests; never call real AWS accounts from tests.
- Run `pytest` and any configured linters/formatters before finishing.

## AWS / boto3
- Create boto3 clients/resources with explicit region and credentials from the environment or IAM roles; never literal access keys.
- Catch `botocore.exceptions.ClientError` explicitly and log error codes without leaking sensitive payloads.
- Make scripts idempotent: check before create/update, use conditional writes, and confirm before destructive operations.
- Paginate list calls with paginators instead of assuming a single page.
- Configure retries with backoff (or boto3 retry config) for throttling and transient errors.
- Apply least privilege: request only the IAM actions the code actually uses.
