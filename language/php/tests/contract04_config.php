<?php

declare(strict_types=1);

namespace Praxo\Contract04Tests;

require_once __DIR__ . '/contract04_support.php';

use Praxo\Core\Contract04\ConfigAssembler;
use Praxo\Core\Contract04\ConfigCandidateBindings;
use Praxo\Core\Contract04\ConfigException;
use Praxo\Core\Contract04\ConfigLoader;
use Praxo\Core\Contract04\LegacyConfigLoader;
use Praxo\Core\Contract04\McpBindingAbsentException;
use Praxo\Core\Contract04\McpServerBinding;
use Praxo\Core\Contract04\McpServerPlan;
use Praxo\Core\Session;

check(\Praxo\Core\SPEC_VERSION === '0.4.0', 'active SPEC_VERSION must be 0.4.0');
check(ConfigLoader::SUPPORTED_CONTRACT === '0.4.0', '0.4.0 loader contract');
check(LegacyConfigLoader::SUPPORTED_CONTRACT === '0.3.0', 'legacy loader contract');

$propDir = fixturePath('spec/proposals/portable-config') . '/';
$manifest = readJsonFile(fixturePath('spec/proposals/0.4.0/config-manifest.json'));
check($manifest['targetSpecVersion'] === '0.4.0' && count($manifest['cases']) === 40,
    'config manifest must have 40 cases for 0.4.0');
$counts = [];
foreach ($manifest['cases'] as $case) {
    $counts[$case['source']] = ($counts[$case['source']] ?? 0) + 1;
    $label = $case['source'] . '/' . $case['file'];
    $raw = to04Json($propDir . $case['file']);
    $allow = (bool) $case['hostAllowNoPolicy'];
    $diags = ConfigLoader::validate($raw, $allow);
    check(($diags === []) === $case['valid'], 'validate validity mismatch ' . $label);
    $state = new State();
    $bindings = SupportBindings::forDocumentString($raw, $state);
    $bindings->installer = new TestInstaller($state);
    $result = ConfigLoader::assemble($raw, $bindings, $allow);
    if ($case['valid']) {
        check($result->isSuccess(), 'valid case rejected: ' . $label . ' '
            . implode(',', diagKeys($result->diagnostics)));
        check(strlen($result->report->revision) === 64, 'revision digest ' . $label);
        $run = $result->agent()->run(new Session('manifest'), 'go');
        check($run->output === 'configured' && $state->modelCalls === 1,
            'assembled agent run output ' . $label);
        check($result->release() === [], 'release should be clean ' . $label);
    } else {
        check(!$result->isSuccess() && $result->diagnostics !== [],
            'invalid case accepted: ' . $label);
        foreach ($case['expect'] as $expected) {
            check(hasDiag($result->diagnostics, $expected['stage'], $expected['code']),
                'missing ' . $expected['stage'] . '/' . $expected['code'] . ' for ' . $label);
        }
        $first = $result->diagnostics[0];
        if ($first['stage'] === 'parse' || $first['stage'] === 'schema') {
            check($state->modelFactoryCalls === 0 && $state->opens === 0,
                'pre-binding failure had side effects ' . $label);
        }
    }
}
check($counts['fixtures/manifest.json'] === 32 && $counts['fixtures/mcp-manifest.json'] === 6
    && $counts['strict-numeric/manifest.json'] === 2, 'manifest source counts');

function expectParse(string $text, string $code): void
{
    try {
        ConfigLoader::loadDocument($text);
    } catch (ConfigException $error) {
        check(
            $error->diagnostics[0]['stage'] === 'parse' && $error->diagnostics[0]['code'] === $code,
            "expected parse {$code}, got " . diagKeys($error->diagnostics)[0],
        );
        return;
    }
    throw new \RuntimeException("expected parse failure {$code}");
}

expectParse('{"a":{"k":1,"k":2},"agent":{}}', 'CONFIG_JSON_DUPLICATE_KEY');
expectParse('{"a":"\\u0061","a":"b"}', 'CONFIG_JSON_DUPLICATE_KEY');
expectParse('{"a":1} trailing', 'CONFIG_JSON_TRAILING');
check(ConfigLoader::loadDocument('{"a":1}   ') !== null, 'trailing whitespace allowed');
expectParse('{"a":NaN}', 'CONFIG_JSON_INVALID');
expectParse('{"extensions":[{"id":"x","config":{"v":1e999}}]}', 'CONFIG_JSON_INVALID');
expectParse('{"a":01}', 'CONFIG_JSON_INVALID');
expectParse('{"a":"\\ud800"}', 'CONFIG_JSON_INVALID');
expectParse("{\"a\":\"\xC0\xAF\"}", 'CONFIG_JSON_INVALID_UTF8');
expectParse(str_repeat(' ', 1048577), 'CONFIG_JSON_TOO_LARGE');
expectParse('[]', 'CONFIG_JSON_NOT_OBJECT');

$legacyRaw = (string) file_get_contents($propDir . 'example.catalog-read.json');
$upgraded = to04Json($propDir . 'example.catalog-read.json');
$legacyBindings = SupportBindings::forDocumentString($legacyRaw);
$legacyBindings->installer = new TestInstaller($legacyBindings->state);
$loaded = LegacyConfigLoader::assemble($legacyRaw, $legacyBindings, false);
check($loaded->isSuccess(), 'legacy 0.3.0 doc must load on legacy loader');
$upgradedBindings = SupportBindings::forDocumentString($upgraded);
$upgradedBindings->installer = new TestInstaller($upgradedBindings->state);
$legacyUpgraded = LegacyConfigLoader::assemble($upgraded, $upgradedBindings, false);
check(!$legacyUpgraded->isSuccess()
    && hasDiag($legacyUpgraded->diagnostics, 'semantics', 'CONFIG_CONTRACT_UNSUPPORTED'),
    'legacy loader accepted 0.4.0 document');
$newLegacy = ConfigLoader::assemble($legacyRaw, SupportBindings::forDocumentString($legacyRaw), false);
check(!$newLegacy->isSuccess()
    && hasDiag($newLegacy->diagnostics, 'semantics', 'CONFIG_CONTRACT_UNSUPPORTED'),
    '0.4.0 loader accepted legacy 0.3.0 document');

$configFixture = readJsonFile(fixturePath('spec/proposals/0.4.0/configuration.json'));
check(count($configFixture['cases']) === 8, '8 MCP scenarios expected');
foreach ($configFixture['cases'] as $case) {
    $document = json_decode(json_encode($configFixture['document'], JSON_THROW_ON_ERROR), true, 512, JSON_THROW_ON_ERROR);
    $server = &$document['mcpServers'][0];
    if (array_key_exists('required', $case)) {
        $server['required'] = $case['required'];
    }
    if (isset($case['inlineCommand'])) {
        $server['command'] = $case['inlineCommand'];
    }
    unset($server);
    $raw = json_encode($document, JSON_THROW_ON_ERROR);
    $state = new State();
    $bindings = SupportBindings::forDocumentString($raw, $state);
    $capabilities = $case['hostCapabilities'] ?? ['final-tool-reauthorization'];
    $bindings->caps = [];
    foreach ($capabilities as $capability) {
        $bindings->caps[$capability] = true;
    }
    $mode = $case['bindings'];
    $planner = static function (string $id, string $binding) use ($mode, $configFixture): McpServerPlan {
        if ($mode === 'absent') {
            throw new McpBindingAbsentException();
        }
        $instance = new McpServerBinding(
            (string) $configFixture['binding']['id'],
            (string) $configFixture['binding']['binding'],
            $configFixture['binding']['capabilities'],
        );
        if ($mode === 'mismatched') {
            $instance = new McpServerBinding($instance->id, 'mcp.other.v1', $instance->capabilities);
        } elseif ($mode === 'missing-capability') {
            $instance = new McpServerBinding($instance->id, $instance->binding, ['tools.list']);
        } elseif ($mode !== 'matching') {
            throw new \RuntimeException('unknown scenario ' . $mode);
        }
        return new McpServerPlan($instance, null);
    };
    $candidateBindings = new ConfigCandidateBindings($bindings, $planner);
    $installed = $case['installedContract'] ?? '0.4.0';
    $result = ConfigAssembler::assemble($raw, $candidateBindings, false, null, null, $installed, true);
    $decision = 'accepted';
    if (!$result->isSuccess()) {
        $map = [
            'CONFIG_CONTRACT_UNSUPPORTED' => 'contract-denied',
            'CONFIG_CAPABILITY_UNSUPPORTED' => 'capability-denied',
            'CONFIG_BINDING_UNRESOLVED' => 'binding-denied',
            'CONFIG_SCHEMA_INVALID' => 'schema-denied',
        ];
        $firstCode = $result->diagnostics[0]['code'] ?? '';
        $decision = $map[$firstCode] ?? ('unexpected:' . $firstCode);
    }
    check($decision === $case['expect']['decision'],
        $case['id'] . ' decision got ' . $decision);
    check($result->report->skippedMcpServers === $case['expect']['skipped'],
        $case['id'] . ' skipped mismatch');
    if ($decision === 'accepted') {
        $run = $result->agent()->run(new Session($case['id']), 'run');
        check($run->output === 'configured' && $state->modelCalls === 1,
            $case['id'] . ' native accepted run');
        check($result->release() === [], $case['id'] . ' release clean');
    } else {
        check($state->modelFactoryCalls === 0 && $state->opens === 0,
            $case['id'] . ' rejected candidate resolved model or opened transport');
    }
}

echo "php contract04 config tests passed\n";
