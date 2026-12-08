## [Unreleased]

- Activate the target bundle before inherited Ruby preloads, preserving Ruby options, and report bundle setup failures consistently as exit status 2 in terminals and pipes.
- Refuse unrecognized allowlist files, directories, and symlinks before `init` or `review` writes approvals.
- Review and initialize shadowed anonymous-method patches once per class/type/name/source identity.
- Attribute apps nested in versioned gem checkouts to the application while retaining vendored gem attribution.

## [0.1.0] - 2026-05-23

- Initial release
