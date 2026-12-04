# ADR-0002: Safety-first storage operations

**Status:** confirmed product policy, 2026-10-23.

**Context:** captured media and source assets can be irreplaceable, network destinations can fail, and 'backup' is not synonymous with 'verified recoverability'.

**Decision:** no unattended permanent deletion. Scan/preview without writes; require explicit roots and policy approvals for moves and archive; demand SHA-256 remote readback, actual restoration, grace and separate owner approval before considering local removal. Separate Rclone media archives and Restic backups. Protect project code, photos and unknown files by default.

**Consequences:** more work and less immediately reclaimed space, but sharply lower risk of data loss and defensible audit trail.
