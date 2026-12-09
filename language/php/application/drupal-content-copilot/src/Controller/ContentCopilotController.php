<?php

declare(strict_types=1);

namespace Drupal\praxo_content_copilot\Controller;

use Drupal\Core\Controller\ControllerBase;
use Drupal\Core\Session\AccountInterface;
use Drupal\node\NodeInterface;
use Drupal\praxo_content_copilot\Service\ContentCopilotFactory;
use Symfony\Component\DependencyInjection\ContainerInterface;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;

final class ContentCopilotController extends ControllerBase
{
    public function __construct(
        private readonly ContentCopilotFactory $copilotFactory,
        private readonly AccountInterface $account,
    ) {
    }

    public static function create(ContainerInterface $container): static
    {
        return new static(
            $container->get('praxo_content_copilot.factory'),
            $container->get('current_user'),
        );
    }

    public function ask(NodeInterface $node, Request $request): JsonResponse
    {
        $payload = json_decode($request->getContent(), true);
        if (!is_array($payload) || !is_string($payload['prompt'] ?? null)) {
            return new JsonResponse(['error' => 'prompt is required'], 400);
        }

        $tenant = $node->hasField('field_praxo_tenant')
            ? (string) $node->get('field_praxo_tenant')->value
            : 'default';

        $copilot = $this->copilotFactory->create($tenant, (string) $node->id(), $payload['prompt']);
        $result = $copilot->ask(
            $tenant,
            (string) $node->id(),
            $payload['prompt'],
            (string) $this->account->id(),
        );

        return new JsonResponse([
            'answer' => $result['output'],
            'draft' => $result['draft'],
            'reads' => $result['reads'],
            'drafts' => $result['drafts'],
            'publishes' => $result['publishes'],
        ]);
    }
}
