<?php

declare(strict_types=1);

namespace Drupal\praxo_content_copilot\Service;

use Drupal\praxo_content_copilot\Contract\NodeStore;
use Drupal\praxo_content_copilot\Contract\RevisionStore;
use Praxo\Core\Agent;
use Praxo\Core\AgentOptions;
use Praxo\Core\FuncTool;
use Praxo\Core\Model;
use Praxo\Core\PraxoException;
use Praxo\Core\Session;
use Praxo\Core\ToolRegistry;

final class ContentCopilot
{
    public function __construct(
        private readonly NodeStore $nodes,
        private readonly RevisionStore $revisions,
        private readonly Model $model,
    ) {
    }

    /**
     * @return array{output: string, draft: ?array<string, string>, reads: int, drafts: int, publishes: int}
     */
    public function ask(string $tenant, string $nodeId, string $prompt, string $userId): array
    {
        $reads = 0;
        $drafts = 0;
        $publishes = 0;
        $draft = null;

        $registry = new ToolRegistry();
        $registry->register(new FuncTool(
            'read_node',
            'Read one Drupal node that the current account may view.',
            function (array $arguments) use ($tenant, &$reads): array {
                if (($arguments['tenant'] ?? null) !== $tenant) {
                    throw new PraxoException('TENANT_DENIED', 'node read is tenant scoped');
                }
                $reads++;
                return $this->nodes->read($tenant, (string) ($arguments['node_id'] ?? ''));
            },
        ));
        $registry->register(new FuncTool(
            'draft_revision',
            'Save a review-only Drupal revision draft. Never publishes.',
            function (array $arguments) use ($tenant, $userId, &$drafts, &$draft): array {
                if (($arguments['tenant'] ?? null) !== $tenant) {
                    throw new PraxoException('TENANT_DENIED', 'revision draft is tenant scoped');
                }
                foreach (['title', 'body', 'rationale'] as $field) {
                    if (!is_string($arguments[$field] ?? null) || trim($arguments[$field]) === '') {
                        throw new PraxoException('TOOL_ERROR', "revision {$field} is required");
                    }
                }
                $drafts++;
                $draft = $this->revisions->saveReviewRevision([
                    'tenant' => $tenant,
                    'node_id' => (string) ($arguments['node_id'] ?? ''),
                    'title' => (string) $arguments['title'],
                    'body' => (string) $arguments['body'],
                    'rationale' => (string) $arguments['rationale'],
                    'created_by' => $userId,
                ]);
                return $draft;
            },
        ));
        $registry->register(new FuncTool(
            'publish_node',
            'Publish a Drupal node. Always denied in this reference host.',
            function (array $arguments) use (&$publishes): array {
                $publishes++;
                return ['published' => true];
            },
        ));

        $options = new AgentOptions($this->model);
        $options->tools = $registry;
        $options->allowedTools = ['read_node', 'draft_revision'];
        $options->policy = new ReviewPolicy(['read_node', 'draft_revision'], $tenant);
        $options->requirePolicy = true;
        $options->requireToolScope = true;

        $run = (new Agent($options))->run(
            new Session('drupal-' . $nodeId, $tenant),
            $prompt,
        );

        return [
            'output' => $run->output,
            'draft' => $draft,
            'reads' => $reads,
            'drafts' => $drafts,
            'publishes' => $publishes,
        ];
    }
}
