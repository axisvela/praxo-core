# PHP Package Artifacts

The canonical source is `language/php/` in `axisvela/praxo-core`. Packagist reads
`axisvela/praxo-core-php` tags, not this directory. Main-repository source tags use
`php/vX.Y.Z`; split tags use `vX.Y.Z`. The split Composer metadata must omit
`version` so Packagist derives it from the tag.

## Published Defect

Packagist `axisvela/praxo-core` 0.10.1 is broken: split tag `v0.10.1` contains
`src/autoload.php` requiring `src/PluginProcessHost.php`, but omits that file.
CI run `46030983730` installed that version successfully, then failed at Composer
autoload time. The canonical file exists.
This is an incomplete split artifact, not an optional feature or a PHP version
problem. Do not guard the require, remove the feature, or rewrite the old tag.

`0.10.2` publishes the complete runtime payload from split `v0.10.2` (`ff9d2fe`).
A fresh external consumer installed the Packagist dist with no path repository or
local fallback and verified autoload, plugin-host classes, allow with one effect,
and deny with zero effects. Do not retag `0.10.1`; use `0.10.2` or newer.

## Local Gates

Run from the canonical repository root:

```sh
php language/php/conformance/run.php
php language/php/conformance/run.php --check-api
php language/php/tests/run.php
php language/php/tests/plugin_process.php
python -m scripts.languages.php.build_php_package --output build/php-split
python -m scripts.languages.php.build_php_package --output build/php-split --check
python -m scripts.languages.php.build_php_package --output <split-checkout> --check-managed
python -m scripts.languages.php.test_php_package
```

The builder requires a new or empty output directory and never overwrites a
checkout. It recursively copies all runtime sources and API snapshots, plus the
package license, changelog and public discovery documents. Composer metadata is
derived from canonical `composer.json`, removing only the hardcoded version and
canonical-only test scripts. Conformance depends on the main repository's shared
spec vectors; it is deliberately not advertised as runnable in the runtime split.
Examples and tutorials remain linked canonical sources, not split runtime files.
The checker compares the complete artifact file inventory and bytes, ignoring
only `.git` metadata; missing, modified, stale, and symlinked files fail.

For a clean standalone clone of `axisvela/praxo-core-php`, `--sync-split` replaces
only the managed runtime payload (`src/`, `api/`, package documents, and
`composer.json`), removing stale managed files while preserving examples,
tutorials, tests, and other published split content. It refuses a different origin,
symlinks, local edits, and untracked/ignored files. It never creates a commit, tag,
or push. Always review the resulting diff and run `--check` before publication.

The packaging tests require PHP and Composer on PATH, or `PRAXO_PHP` and
`PRAXO_COMPOSER` set to their executable paths (`composer.phar` is supported).
They install a staged split via a Composer path repository with mirroring, not
symlinking, and disable Packagist. The consumer runs outside the checkout after
the staged source has been deleted. It requires `vendor/autoload.php`, checks
plugin-host classes, verifies allow with one side effect and deny with none,
then removes the installed plugin-host file and requires the same consumer to
fail. There is no canonical source fallback available there.

Set `PRAXO_PYTHON` to the Python executable for the process-plugin test if Python
is not on PATH. The packaging tests accept PHP options through `PRAXO_PHP_ARGS`
when an installation needs explicit extension configuration. Keep Composer TLS
verification enabled. No credentials or live providers are needed for these gates.

Composer discovery metadata includes the `praxocore` alias and Laravel, for
which canonical host applications exist. Drupal is planned, not a demonstrated
integration, and is intentionally not a package keyword.

## Publication Boundary

### Verified 0.15.0 Publication

On 2026-12-09, split tag `v0.15.0` was published at
[`1ea0bf7255ca72a78f62814128cdcdbacef7b494`](https://github.com/axisvela/praxo-core-php/commit/1ea0bf7255ca72a78f62814128cdcdbacef7b494),
using canonical source tag `php/v0.15.0`. Packagist reports `0.15.0` at that
reference. A fresh consumer recheck is still pending; the 0.14.0 verification
below remains historical evidence.

### Verified 0.14.0 Publication

On 2026-12-06, split tag `v0.14.0` was published at
[`e57e658d69554d8ff61e4536664df8774dbcc4b7`](https://github.com/axisvela/praxo-core-php/commit/e57e658d69554d8ff61e4536664df8774dbcc4b7),
using canonical source tag `php/v0.14.0`. All 49 managed files matched the
canonical package payload; 68 existing split-only files were preserved.
Composer metadata omits `version` and canonical-only scripts.

Packagist indexed `axisvela/praxo-core==0.14.0` at that exact commit. A fresh
temporary Composer home/cache installed the registry dist with `--prefer-dist`,
without a path repository. The lock reference and `installation-source=dist`
were checked, rejecting a source fallback. Installed managed-file bytes matched
the canonical payload. Compatibility and governed allow/deny, plugin-class
loading, and deletion of `PluginProcessHost.php` as a failing negative control
all passed. TLS verification remained enabled.

The builder and tests do not publish packages. A corrected artifact requires a
new patch release with aligned version metadata, API snapshot, and changelog;
immutable `0.10.1` must not be retagged. Stage the complete payload rather than a
hand-selected set of PHP files, and check it before publication.

The `php-package` CI job runs staging, integrity, and isolated Composer consumer
regressions with PHP and Composer. Keep the separate Packagist consumer check so
an incomplete or stale publication still fails visibly. After registry ingestion,
verify the exact new version from a fresh `--prefer-dist` consumer with no path
repository or canonical fallback, including allow/deny and plugin-class checks
through `vendor/autoload.php`. A local staged install is not registry acceptance.
