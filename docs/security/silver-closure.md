# Silver completion gates

Status: incomplete. Passing is the currently earned badge. Development
changes are in draft PR #146 and must not be presented as released behavior.
Passing individual tests does not close an entire criterion.

## Required gates

| Criterion | Evidence required to close | Current gap |
| --- | --- | --- |
| `regression_tests_added50` | A reviewed six-month bug inventory, explicit duplicate reconciliation, and a passing automated assertion for at least half the distinct fixes. | The expanded ledger records 130/242 (53.72%). The earlier 149/238 estimate was unsupported. History completeness and assertion mappings still need final review. |
| `input_validation` | A completed field-level inventory of the existing RPC, UCI, link/profile import, archive and engine-output consumers; validation fixes and negative tests for the applicable boundaries. | The current inventory explicitly lists uncovered fields and consumers. Recent RPC and Amnezia checks cover only part of this gate. |
| `crypto_credential_agility` | Separate persistent credential/key files, replacement without compilation, validated runtime resolution, and verified rotation/recovery across the project's existing credential consumers. | Amnezia identity/profile secrets, remaining provider/account state and inbound/subscription credentials need closure. Template paths still need full service lifecycle, UI/export and recovery validation. |

Use [the input inventory](input-validation-inventory.md),
[the credential review](credential-storage-review.md) and
[the regression evidence](regression-evidence.md) as the detailed work lists.
Replace outdated gap statements when evidence closes them; do not keep both
an obsolete gap and an unsupported claim of completion.

## Integration and publication

1. Run the relevant production-path tests in WSL and retain exact commands,
   environment requirements, results and limitations. A mock engine cannot
   establish live provider authentication; a skipped test is not a pass.
2. Resolve CI failures on the exact final commit and finish review of the
   integrated change. Publish the accepted implementation and documentation.
3. Update OpenSSF project 17989 with immutable public evidence links. Change
   a criterion to Met only after its complete gate above is supported.
4. Read the resulting official project state and verify that the badge is
   Silver before reporting success.

These gates track the existing Silver task. They are not a claim that the
current work satisfies the criteria, nor a substitute for the criteria.
