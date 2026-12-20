# Reconnaissance and hunting

## Reconnaissance

Inventory executable languages, package and build manifests, generated code, entry points, exposed services, identity and policy owners, stores, queues, external calls, deployment definitions, release automation, local application boundaries, and test facilities. Record exclusions rather than silently skipping them.

Map lower-trust principals to assets and actions. Follow data and authority from entry through canonicalization, authorization, mutation, persistence, asynchronous work, external effects, and response. The last trusted decision before the effect is the preferred fix location.

## Coverage classes

Create a ledger unit for each applicable class and bounded subsystem:

- authentication, account registration and linking, recovery, multifactor authentication, and session lifecycle (`http-identity.md`);
- object, function, property, and tenant authorization, including GraphQL fields, mutations, and subscription delivery (`security.md`);
- input canonicalization and duplicate parameters, injection including server-side templates, prototype pollution, unsafe parsing, upload, path, and server-side fetch (`security.md`);
- HTTP framing, cache partitioning, and identity protocols, including OAuth/OIDC and PKCE, SAML, JWT verification and key trust, and WebAuthn (`http-identity.md`);
- secrets and cryptography (`security.md`), data copies, deletion, restore, export, and logs (`data-isolation.md`);
- queue, worker, webhook, protocol, replay, ordering, and message authenticity (`protocols-messaging.md`);
- client, desktop, mobile, browser extensions, embedded browser, local storage, deep link, and IPC boundaries (`client-surface.md` and `local-application.md`);
- native, unsafe, foreign-function, loader, plugin, kernel, and driver boundaries (`native-interface.md`);
- cloud identity, public exposure, object storage grants, metadata isolation from application fetches, serverless triggers, network policy, and deployment drift (`cloud-deployment.md`);
- build, CI trust of event input and checkout, immutable build inputs, generated artifacts, provenance, signing, release, and dependency introduction (`supply-chain-release.md`);
- resource exhaustion, GraphQL query and batch budgets, costly parsing, unbounded automation, and business-flow abuse (`availability-abuse.md`);
- business-flow races, including check-then-act gaps and non-atomic consumption of single-use state (`security.md` and `http-identity.md`);
- generative model, retrieval, tool permission, action binding, prompt injection, and agent isolation (`learned-systems.md`).

Route package advisories and dependency reachability to `dependency-audit`. The security audit records that coverage unit and links its result; it does not duplicate the package assessment.

The named companion files belong to `engineering-audit`. Split a ledger unit when one control can be covered while another remains unreviewed; do not make a separate unit per protocol when the product has no such surface.

## Attacker-path coverage

When the request is framed as an infiltration or exfiltration test or names an attacker-path stage, use the stage map in `engineering-audit/security.md` for source and policy review.

Use one ledger unit per stage and subsystem. Reference evidence from related coverage units when the checks overlap. Use `out_of_scope` with a reason when a stage has no corresponding surface. An applicable stage with missing evidence remains part of the review.

## Hunting discipline

Search broadly, then trace narrowly. A text or syntax match is a candidate, not a finding. For each candidate, identify the least-trusted reachable principal, prove the trust boundary, trace to a sensitive sink, and seek an existing control in another layer before escalating.

Review and accumulate findings iteratively. Do not wait for every coverage unit or a drafted regression guard before recording a candidate that already has enough evidence for its verdict. Review high-impact controls first. If source, policy, and existing tests cannot substantiate the claimed result, keep high-potential candidates as `needs_validation` with blockers and the control evidence still needed.

Use existing local security tests for bounded evidence of control behavior. Do not generate fix patches during review. A finding does not require writing a new product regression test before reporting it.

Workers may share read-only reconnaissance, but each coverage unit has one owner. Evidence filenames must be deterministic enough to review and must not contain secrets or private customer data.
