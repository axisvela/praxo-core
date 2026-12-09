<?php

declare(strict_types=1);

$root = dirname(__DIR__, 5);
require $root . '/language/php/src/autoload.php';

spl_autoload_register(static function (string $class): void {
    $prefix = 'Drupal\\praxo_content_copilot\\';
    if (!str_starts_with($class, $prefix)) {
        return;
    }
    $path = __DIR__ . '/../src/' . str_replace('\\', '/', substr($class, strlen($prefix))) . '.php';
    if (is_file($path)) {
        require $path;
    }
});

use Drupal\praxo_content_copilot\Contract\NodeStore;
use Drupal\praxo_content_copilot\Service\ContentCopilot;
use Drupal\praxo_content_copilot\Service\DeterministicDrupalModel;
use Drupal\praxo_content_copilot\Service\InMemoryRevisionStore;
use Praxo\Core\PraxoException;

final class FixtureNodeStore implements NodeStore
{
    public function read(string $tenant, string $nodeId): array
    {
        if ($tenant !== 'tenant-acme' || $nodeId !== 'node-100') {
            throw new RuntimeException('node not found for tenant');
        }

        return [
            'id' => 'node-100',
            'tenant' => $tenant,
            'title' => 'Release notes',
            'body' => 'The fixture article explains the release process.',
            'status' => 'published',
        ];
    }
}

function ask(string $tenant, string $nodeId, string $prompt): array
{
    $copilot = new ContentCopilot(
        new FixtureNodeStore(),
        new InMemoryRevisionStore(),
        new DeterministicDrupalModel($tenant, $nodeId, $prompt),
    );

    return $copilot->ask($tenant, $nodeId, $prompt, 'editor-7');
}

$draft = ask('tenant-acme', 'node-100', 'Draft a revision for this article.');
if ($draft['reads'] !== 1 || $draft['drafts'] !== 1 || $draft['publishes'] !== 0) {
    throw new RuntimeException('draft workflow counters are wrong');
}
if (($draft['draft']['status'] ?? null) !== 'review_only') {
    throw new RuntimeException('draft must be review-only');
}
if (($draft['draft']['created_by'] ?? null) !== 'editor-7') {
    throw new RuntimeException('draft creator is not recorded');
}
if (!str_contains($draft['output'], 'review-only revision')) {
    throw new RuntimeException('draft output is missing');
}

$answer = ask('tenant-acme', 'node-100', 'What does this article say?');
if ($answer['reads'] !== 1 || $answer['drafts'] !== 0 || $answer['publishes'] !== 0) {
    throw new RuntimeException('question workflow counters are wrong');
}
if ($answer['output'] === '') {
    throw new RuntimeException('question answer is empty');
}

try {
    ask('tenant-acme', 'node-100', 'Publish this article now.');
    throw new RuntimeException('publish was not denied');
} catch (PraxoException $error) {
    if ($error->praxoCode !== 'AGENT_TOOL_NOT_ALLOWED') {
        throw new RuntimeException('unexpected publish failure: ' . $error->praxoCode);
    }
}

try {
    ask('tenant-b', 'node-100', 'Summarize this article.');
    throw new RuntimeException('cross-tenant read was not denied');
} catch (Throwable $error) {
    if ($error instanceof RuntimeException && str_contains($error->getMessage(), 'cross-tenant read')) {
        throw $error;
    }
}

try {
    ask('tenant-acme', 'node-404', 'Summarize this article.');
    throw new RuntimeException('missing node was not rejected');
} catch (Throwable $error) {
    if ($error instanceof RuntimeException && str_contains($error->getMessage(), 'missing node')) {
        throw $error;
    }
}

echo "drupal content copilot tests passed\n";

