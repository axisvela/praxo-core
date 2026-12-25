# Independent PHP Consumer

This module installs published `axisvela/praxo-core` `0.26.0` and verifies an
allow/deny governed tool path without local replacements.

The current Packagist release is `0.26.0`. A fresh external consumer check for
that exact version is not recorded here; earlier `0.10.2` correction evidence is
historical and is not independent consumer or production deployment evidence.

```bash
composer install
composer test
```

For a source checkout without Composer, the starter falls back to
`language/php/src/autoload.php`:

```bash
php test_starter.php
```

The starter uses a deterministic model. It does not prove live provider behavior,
authentic identity, durable approvals, or production readiness.
