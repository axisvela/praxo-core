<?php

declare(strict_types=1);

namespace Drupal\praxo_content_copilot\Service;

use Praxo\Core\Message;
use Praxo\Core\Model;
use Praxo\Core\Request;
use Praxo\Core\Response;
use Praxo\Core\ToolCall;

final class DeterministicDrupalModel implements Model
{
    private int $step = 0;

    public function __construct(
        private readonly string $tenant,
        private readonly string $nodeId,
        private readonly string $prompt,
    ) {
    }

    public function generate(Request $request): Response
    {
        $this->step++;
        $publish = stripos($this->prompt, 'publish') !== false;
        $draft = stripos($this->prompt, 'draft') !== false
            || stripos($this->prompt, 'revision') !== false;

        if ($publish && $this->step === 1) {
            return new Response(Message::assistant('', [
                new ToolCall('publish-1', 'publish_node', [
                    'tenant' => $this->tenant,
                    'node_id' => $this->nodeId,
                ]),
            ]));
        }

        if ($this->step === 1) {
            return new Response(Message::assistant('', [
                new ToolCall('read-1', 'read_node', [
                    'tenant' => $this->tenant,
                    'node_id' => $this->nodeId,
                ]),
            ]));
        }

        if ($draft && $this->step === 2) {
            return new Response(Message::assistant('', [
                new ToolCall('draft-1', 'draft_revision', [
                    'tenant' => $this->tenant,
                    'node_id' => $this->nodeId,
                    'title' => 'Review revision for node ' . $this->nodeId,
                    'body' => 'Draft prepared from the host request. A Drupal editor must review and save the revision.',
                    'rationale' => 'The copilot answers from the current node and never publishes directly.',
                ]),
            ]));
        }

        return new Response(Message::assistant(
            $draft
                ? 'A review-only revision has been prepared for node ' . $this->nodeId . '.'
                : 'The copilot reviewed node ' . $this->nodeId . ' and prepared an answer for the host to display. A Drupal editor must verify the content.'
        ));
    }
}
