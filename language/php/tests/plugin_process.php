<?php

declare(strict_types=1);

require __DIR__ . '/../src/autoload.php';

use Praxo\Core\PluginProcessConfig;
use Praxo\Core\PluginProcessHost;

$python = getenv('PRAXO_PYTHON');
if ($python === false || $python === '') {
    $python = PHP_OS_FAMILY === 'Windows' ? 'python.exe' : 'python3';
    foreach (explode(PATH_SEPARATOR, getenv('PATH') ?: '') as $dir) {
        foreach (['python3', 'python', 'python3.exe', 'python.exe'] as $name) {
            $candidate = $dir . DIRECTORY_SEPARATOR . $name;
            if (is_executable($candidate)) {
                $python = $candidate;
                break 2;
            }
        }
    }
}
$host = new PluginProcessHost(new PluginProcessConfig(
    'com.example.echo',
    $python,
    [__DIR__ . '/fixtures/process_plugin.py'],
));
$host->start();
try {
    $response = $host->invoke('tool.provider', 'echo', '{"text":"hi"}');
    if ($response !== '{"text":"hi"}') {
        throw new RuntimeException('unexpected response: ' . $response);
    }
    if ($host->invoke('tool.provider', 'env', 'PATH') !== '') {
        throw new RuntimeException('parent environment leaked');
    }
    if ($host->invoke('tool.provider', 'env', 'PRAXOVELA_PLUGIN_TOKEN') === '') {
        throw new RuntimeException('plugin token environment missing');
    }
    echo "php plugin process tests passed\n";
} finally {
    $host->stop();
}
