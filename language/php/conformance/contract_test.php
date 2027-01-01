<?php

declare(strict_types=1);

namespace Praxo\Conformance;

function testContractSelection(): void
{
    check(CONTRACT_VERSION === '0.5.0' && \Praxo\Core\SPEC_VERSION === CONTRACT_VERSION, 'active contract version mismatch');
    $root = sys_get_temp_dir() . '/praxo-contract-' . bin2hex(random_bytes(8));
    try {
        check(runAll($root) !== [], 'missing catalog accepted');
        $spec = $root . '/spec';
        mkdir($spec . '/vectors', 0700, true);
        foreach (glob(contractVectors(repoRoot()) . '/*.json') ?: [] as $file) {
            copy($file, $spec . '/vectors/' . basename($file));
        }
        file_put_contents($spec . '/SPEC_VERSION', '0.5.0');
        $catalog = ['schema' => 1, 'versions' => [
            '0.2.0' => ['status' => 'supported', 'vectors' => 'vectors-0.2.0'],
            '0.3.0' => ['status' => 'supported', 'vectors' => 'vectors-0.3.0'],
            '0.4.0' => ['status' => 'supported', 'vectors' => 'vectors-0.4.0'],
            '0.5.0' => ['status' => 'active', 'vectors' => 'vectors'],
        ]];
        file_put_contents($spec . '/contract-versions.json', json_encode($catalog, JSON_THROW_ON_ERROR));
        check(runAll($root) === [], 'active SDK version not selected');
        $fixture = $spec . '/vectors/toolcall.json';
        $original = json_decode(file_get_contents($fixture), true, 512, JSON_THROW_ON_ERROR);
        foreach (['version', 'unknown', 'empty', 'duplicate'] as $mutation) {
            $data = $original;
            switch ($mutation) {
                case 'version': $data['specVersion'] = '9.0.0'; break;
                case 'unknown': $data['group'] = 'unknown'; break;
                case 'empty': $data['vectors'] = []; break;
                case 'duplicate': $data['vectors'][] = $data['vectors'][0]; break;
            }
            file_put_contents($fixture, json_encode($data, JSON_THROW_ON_ERROR));
            check(runAll($root) !== [], 'accepted mutation: ' . $mutation);
        }
        unlink($fixture);
        check((bool) array_filter(runAll($root),
            static fn ($failure): bool => str_starts_with($failure, 'missing required vector group:')),
            'missing group accepted');
        foreach ([[], ['status' => 'proposed'], ['status' => 'supported', 'vectors' => ''],
            ['status' => 'supported', 'vectors' => '..']] as $entry) {
            $catalog['versions']['0.5.0'] = $entry;
            file_put_contents($spec . '/contract-versions.json', json_encode($catalog, JSON_THROW_ON_ERROR));
            check(str_starts_with(runAll($root)[0], 'contract:'), 'invalid contract accepted');
        }
        file_put_contents($spec . '/SPEC_VERSION', '9.0.0');
        check(str_starts_with(runAll($root)[0], 'contract:'), 'catalog mismatch accepted');
    } finally {
        removeTree($root);
    }
    echo "contract selection self-tests passed\n";
}
