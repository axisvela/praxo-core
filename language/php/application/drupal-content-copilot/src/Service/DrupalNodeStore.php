<?php

declare(strict_types=1);

namespace Drupal\praxo_content_copilot\Service;

use Drupal\Core\Entity\EntityTypeManagerInterface;
use Drupal\Core\Session\AccountInterface;
use Drupal\praxo_content_copilot\Contract\NodeStore;
use RuntimeException;

final class DrupalNodeStore implements NodeStore
{
    public function __construct(
        private readonly EntityTypeManagerInterface $entityTypeManager,
        private readonly AccountInterface $account,
    ) {
    }

    public function read(string $tenant, string $nodeId): array
    {
        if (!ctype_digit($nodeId)) {
            throw new RuntimeException('invalid node id');
        }

        $node = $this->entityTypeManager->getStorage('node')->load($nodeId);
        if ($node === null) {
            throw new RuntimeException('node not found');
        }
        if (!$node->access('view', $this->account)) {
            throw new RuntimeException('node access denied');
        }

        $nodeTenant = $node->hasField('field_praxo_tenant')
            ? (string) $node->get('field_praxo_tenant')->value
            : 'default';
        if ($nodeTenant !== $tenant) {
            throw new RuntimeException('node tenant mismatch');
        }

        return [
            'id' => (string) $node->id(),
            'tenant' => $nodeTenant,
            'title' => (string) $node->label(),
            'body' => $node->hasField('body') ? (string) $node->get('body')->value : '',
            'status' => $node->isPublished() ? 'published' : 'unpublished',
        ];
    }
}
