# db/fixtures: made-up sample data

`sample_families.sql` holds invented people for local runs and tests. No real person's
data ever goes here, and no real email address: every address uses the reserved
`example.test` domain.

| Who | users.id | Sign-in object id | Circle |
| --- | --- | --- | --- |
| Carer A1 | `10000000-0000-4000-8000-000000000001` | `oid-a1` | Primary caregiver of family A |
| Carer A2 | `10000000-0000-4000-8000-000000000002` | `oid-a2` | Secondary caregiver of family A |
| Carer B1 | `20000000-0000-4000-8000-000000000001` | `oid-b1` | Primary caregiver of family B |
| Outsider | `90000000-0000-4000-8000-000000000001` | `oid-outsider` | None |

Family A's person cared for is `30000000-0000-4000-8000-000000000001` in circle
`40000000-0000-4000-8000-000000000001`; family B's is `...0002` in circle `...0002`.

All identities use the stand-in issuer `https://stand-in.giv.test/v2.0` and tenant
`stand-in-tenant`, so `uv run poe token --user a1` signs in as Carer A1 locally.

The same values live in `tests/support/families.py`; change both together.
The loader runs this file as the superuser after the schema, so row-level security does
not get in the way while loading.
