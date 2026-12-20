# Reproduce property failures and target observed module methods

## Participants

Andrei Makarov (@amkisko)

## Decisions

- Keep property execution opt-in. Run trusted files in one supervised child. Keep seed replay available without storing inputs. Require public revision declarations for verification and separate permission for private storage.
- Use source order for a static module export and a competing singleton definition in the same file. Resolve observed operator names literally.

## Effects

- Add deterministic generated inputs, explicit examples, single-case replay and optional shrinking with bounded proposals. Keep confirmed failures visible after optional search exhaustion.
- Verify the recorded failure, generator, examples, declared context and public fixture digests before invoking the property. Reject malformed evidence and inconsistent branch choices. Allow a changed workload revision only in regression mode with a retained case.
- Save original and reduced inputs in owner-only files when requested. Exclude `.polyrun-case.json` files from staged project copies.
- Check sequential commands against a model. Require a rejected acknowledgement to preserve the observed queue state. Run separately enabled fault schedules against a clean control on disposable fixtures. Check trigger counts and cleanup.
- Publish optional reports exclusively at fresh paths. Preserve existing evidence and detect competing writers.
- Preserve the output-limit result when an exited child can no longer be signalled and the process group is gone. Surface permission errors for a group that remains present.
- Resolve observed bare and named `module_function` exports before mutation sharding. Honor a later singleton redefinition and reject ambiguous or dynamic copies when the live body cannot be identified.
- Require a nonempty baseline and matching executed examples for direct RSpec mutation checks. Credit a detection only for an assertion failure in the example body with no runner errors. Other commands still rely on exit codes.
- Check missing shards and exchanged outcomes by mutation ID in the experimental Ruby inventory. The inventory runs in one process. It does not provide a persistent CLI plan or a coverage threshold.

## Source

- [Usage and limitations](../QUALITY.md#property-checks)
- [Verification and disposable fixtures](../QUALITY_CONFIGURATION.md#verification-and-disposable-fixtures)
- [Design, source checks and regression evidence](../issues/20261219231513_quality-contracts-and-replay.md)
- [Original observation issue](../issues/20261219225314_observed-module-function-mutation.md)
