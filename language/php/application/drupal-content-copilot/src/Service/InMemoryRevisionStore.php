<?php

declare(strict_types=1);

namespace Drupal\praxo_content_copilot\Service;

use Drupal\praxo_content_copilot\Contract\RevisionStore;

final class InMemoryRevisionStore implements RevisionStore
{
    /** @var array<int, array<string, string>> */
    private array $revisions = [];

    public function saveReviewRevision(array $revision): array
    {
        $id = 'revision-' . (count($this->revisions) + 1);
        $saved = [
            'id' => $id,
            'status' => 'review_only',
            'tenant' => (string) $revision['tenant'],
            'node_id' => (string) $revision['node_id'],
            'title' => (string) $revision['title'],
            'body' => (string) $revision['body'],
            'rationale' => (string) $revision['rationale'],
            'created_by' => (string) $revision['created_by'],
        ];
        $this->revisions[] = $saved;

        return $saved;
    }

    /** @return list<array<string, string>> */
    public function all(): array
    {
        return $this->revisions;
    }
}
