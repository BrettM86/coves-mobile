# Security policy

## Supported versions

Coves Mobile does not maintain multiple release lines. Security fixes land on
`main` and ship in the next App Store and Google Play release; users should keep
the app updated to the latest version.

## Reporting a vulnerability

Do not disclose a suspected vulnerability in a public issue, discussion, or pull
request before maintainers have had a chance to investigate.

Email `support@coves.social` with the subject `Security vulnerability`. This is
the only private reporting channel; GitHub private vulnerability reporting is
not enabled for this repository. Include, where possible:

- the affected platform (iOS/Android), app version or revision, and component;
- the impact and required preconditions;
- reproduction steps or a minimal proof of concept;
- any suggested mitigation; and
- how you would like to be credited.

Leave out real user data and production credentials, and avoid unnecessary
access to third-party systems. Maintainers will coordinate validation, the fix,
and disclosure with the reporter.

For backend authentication, firehose trust, and server-side security
documentation, see the [coves](https://tangled.org/bretton.dev/coves)
repository.
