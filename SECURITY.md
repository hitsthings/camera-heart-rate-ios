# Security Policy

## Supported versions

Only the latest released minor version receives security fixes.

## Reporting a vulnerability

Please **do not** open a public issue.

Report it privately via GitHub's
[private vulnerability reporting](../../security/advisories/new).
Include steps to reproduce and, if possible, the affected version.

You can expect an acknowledgement within 5 working days. We will keep you
informed while we investigate and will credit you in the advisory unless you
prefer otherwise.

## Scope

CameraHeartRate is a pure computation library: it performs no networking, file or
camera access. Relevant issues include crashes or hangs triggered by crafted
input (for example `fatalError` paths or unbounded memory growth), and
incorrect results that could mislead users about their health data.
