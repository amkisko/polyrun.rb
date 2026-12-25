---
name: contract-audit
description: >-
  Audit a written software contract against code, types, executable specs,
  tests or proofs. Use for contract verification, spec-to-code review and
  formal verification when asked whether the formalization captures the
  text or the implementation meets it. Check preconditions, postconditions,
  invariants, exceptions and state transitions. Use for a math audit or
  numerical correctness review against stated formulas, rounding rules or
  tolerances. Skip legal review, standalone derivations, documentary fact
  checks, API schema reviews, transport migrations, whole-tree engineering
  audits and live service intake.
---

# Contract audit

Compare the written requirement with what the program does and what the checks establish. A proof can hold for a weaker rule than the one the author stated.

For API schema or protocol compatibility alone, use `engineering-audit` contract mode. For a transport migration, use `api-contract-migration`. Continue here for a behavioral guarantee such as preserving order on a failed request.

Stay read-only unless the person also asks for a repair. Use the consumer's tools, commands and fixtures.

Read `contract-audit.md` in this skill directory for the procedure, evidence required for each clause and report format.

## Quick reference

```text
written clause -> formal or executable rule -> implementation -> checks -> counterexamples -> verdict per link
```

## Routing

- `claims-audit` for documentary facts and quantities in prose.
- `derivation-audit` for the validity of a symbolic argument on its own.
- `engineering-audit` for broader product and pipeline behavior.
