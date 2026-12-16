# Project governance / حاکمیت پروژه

Zirgozar is a maintainer-led open-source project. The following model applies upon adoption on the default branch.

## Roles and responsibilities

| Role | Current assignment | Responsibilities |
| --- | --- | --- |
| Lead maintainer | [dreamboxone](https://github.com/dreamboxone) | Project direction, issue triage, technical decisions, contributor coordination and release oversight. |
| Repository administrator | dreamboxone | Repository access, protection rules, CI configuration, security reporting and signing-key custody. |
| Reviewer | Authorized reviewers identified by GitHub review records | Independently assess proposed changes and test evidence; do not approve one's own changes or bypass required review. |
| Contributors | Public contribution history | Propose changes, disclose risks, provide tests and respect licensing and conduct requirements. |
| Successor / continuity custodian | [routekernel](https://github.com/routekernel) | Accepted the continuity role in [Issue #114](https://github.com/dreamboxone/zirgozar/issues/114) and reported completion of operational and emergency recovery rehearsals. |

The lead maintainer resolves ordinary technical disagreements after considering public discussion and test evidence. Significant architectural, compatibility, security and governance changes should be described in an issue or pull request. Decisions should record their rationale, affected versions, known limitations and migration needs. Security-sensitive details are handled privately under [SECURITY.md](SECURITY.md).

## Change and release authority

Contributions follow [CONTRIBUTING.md](CONTRIBUTING.md). Required reviews and checks are enforced by the configured repository rules; passing tests alone do not authorize bypassing review. A release must pass the release workflow and the applicable signature and provenance checks. An emergency security fix follows the same protected change process and coordinated disclosure policy. Access grants and signing-key changes require administrator review and documented migration when applicable.

## Continuity plan

### Appointment and rehearsal evidence

On December 16, 2026, routekernel accepted the continuity custodian role in Issue #114.

Completed rehearsal activities:

- Independent development environment setup.
- Successful Go helper build and development smoke checks.
- Package consistency checks: 319 passed, 0 failed.
- LuCI and SBOM tests.
- Independent issue creation and closure in Issue #115.
- The custodian reported acceptance of reviewed changes, secure recovery of release-signing authority, and release operations in the [final rehearsal report](https://github.com/dreamboxone/zirgozar/issues/114#issuecomment-7774721290).

References:

- https://github.com/dreamboxone/zirgozar/issues/114
- https://github.com/dreamboxone/zirgozar/issues/115

The final rehearsal report states that essential operations can resume within seven days without the lead maintainer. The public report records the custodian's attestation; private credentials and recovery instructions are not published.


To establish continuity, the maintainer must designate a trusted and consenting successor or custodian, arrange lawful access to the repository and release infrastructure, and arrange secure recovery of signing and package feed authority without publishing private credentials. Separate recovery instructions from public documentation. Verify that the designated person can triage issues, accept reviewed changes and perform a test release within seven days of confirmed loss of the maintainer. Record the date and scope of a rehearsal without exposing credentials. Review the arrangement annually and whenever critical access changes.

The appointed custodian and completed rehearsal support the project's OpenSSF access_continuity and bus-factor claims. Recheck this capability annually and whenever critical access changes. Do not copy production signing keys into an issue, pull request or unencrypted backup.

## فارسی

مدیریت پروژه بر عهده توسعه‌دهنده اصلی با حساب dreamboxone است. تغییرات بر اساس بحث، مستندات، آزمون و قواعد حفاظت شاخه بررسی می‌شوند. مسئولیت‌های بازبینی مستقل و انتشار نسخه مشخص است. برنامه جانشینی نیازمند تعیین فرد مورد اعتماد، پذیرش مسئولیت و آزمایش واقعی دسترسی است؛ این سند به تنهایی تحقق آن را ثابت نمی‌کند.
