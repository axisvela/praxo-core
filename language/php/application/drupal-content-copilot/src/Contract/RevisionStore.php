<?php

declare(strict_types=1);

namespace Drupal\praxo_content_copilot\Contract;

interface RevisionStore
{
    /**
     * Save a review-only revision. The host owns any durable write.
     *
     * @param array{tenant: string, node_id: string, title: string, body: string, rationale: string, created_by: string} $revision
     * @return array{id: string, status: string, node_id: string, title: string, body: string, rationale: string, created_by: string}
     */
    public function saveReviewRevision(array $revision): array;
}
