<?php

declare(strict_types=1);

namespace Drupal\praxo_content_copilot\Service;

use Drupal\praxo_content_copilot\Contract\NodeStore;
use Drupal\praxo_content_copilot\Contract\RevisionStore;
use Praxo\Core\Model;

final class ContentCopilotFactory
{
    public function __construct(
        private readonly NodeStore $nodes,
        private readonly RevisionStore $revisions,
        private readonly ?Model $model = null,
    ) {
    }

    public function create(string $tenant, string $nodeId, string $prompt): ContentCopilot
    {
        return new ContentCopilot(
            $this->nodes,
            $this->revisions,
            $this->model ?? new DeterministicDrupalModel($tenant, $nodeId, $prompt),
        );
    }
}
