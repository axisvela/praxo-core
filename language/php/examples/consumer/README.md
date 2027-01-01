# Independent PHP Consumer

This module installs published `axisvela/praxo-core` `0.28.0` and verifies an
allow/deny governed tool path without local replacements.

The current Packagist release is `0.28.0`. A fresh external consumer installed
that exact Packagist dist on 2027-01-01 without a path repository or local
fallback (TLS verification enabled, proxy variables cleared for the command)
and passed `test_starter.php`, autoload and `src/PluginProcessHost.php` checks.
Earlier `0.10.2` correction evidence is historical and is not independent
consumer or production deployment evidence.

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
