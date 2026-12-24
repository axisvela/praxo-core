# Frozen vectors Snapshot for Contract 0.3.0

This directory is the version-scoped snapshot of `spec/vectors` for contract `0.3.0`, created before any `0.4.0` activation while `0.3.0` is still active. All contract files here are byte-for-byte copies of `spec/vectors` at snapshot time; this provenance note is extra metadata and is not part of vector/wire payload comparison.

`scripts.checks.check_contract_isolation` verifies that frozen files stay byte-identical to `spec/vectors` while `0.3.0` is active, and that once `0.3.0` becomes `supported` its catalog entry resolves to `vectors-0.3.0` instead of the mutable active directories.
