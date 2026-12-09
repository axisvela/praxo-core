<?php

declare(strict_types=1);

namespace Drupal\praxo_content_copilot\Service;

use Praxo\Core\Action;
use Praxo\Core\Decision;
use Praxo\Core\PolicyHook;

final class ReviewPolicy implements PolicyHook
{
    /** @param list<string> $allowedTools */
    public function __construct(
        private readonly array $allowedTools,
        private readonly string $tenant,
    ) {
    }

    public function authorize(Action $action): Decision
    {
        if ($action->kind === 'model.generate') {
            return Decision::allow('model generation is permitted');
        }
        if ($action->kind === 'tool.invoke' && $action->toolName !== null
            && in_array($action->toolName, $this->allowedTools, true)) {
            if (($action->arguments['tenant'] ?? null) === $this->tenant) {
                return Decision::allow('tenant-scoped content tool');
            }
            return Decision::deny('tool arguments are outside the tenant');
        }

        return Decision::deny('publication and unknown tools require host review');
    }
}
