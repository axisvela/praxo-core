<?php

declare(strict_types=1);

namespace Praxo\LifecycleTests;

use Praxo\Core\Action;
use Praxo\Core\Adapters\OtelLifecycle;
use Praxo\Core\Agent;
use Praxo\Core\BaseMiddleware;
use Praxo\Core\Decision;
use Praxo\Core\ExecutionControls;
use Praxo\Core\FuncTool;
use Praxo\Core\Message;
use Praxo\Core\MiddlewareToolCall;
use Praxo\Core\Model;
use Praxo\Core\PolicyHook;
use Praxo\Core\PraxoException;
use Praxo\Core\Request;
use Praxo\Core\Response;
use Praxo\Core\Session;
use Praxo\Core\ToolCall;

function runToolPathTests(): void
{
    $capture = new Capture();
    $adapter = new OtelLifecycle(transport: $capture);
    $governed = new Agent(options($adapter), new ExecutionControls(toolScope: ['echo']));
    check($governed->run(new Session('s'), 'p')->output === 'result-private', 'governed lifecycle success');
    $adapter->flush();
    check(count(array_filter($capture->spans(), static fn (array $s): bool => $s['name'] === 'tool.attempt')) === 1,
        'governed tool attempt');

    foreach ([false, true] as $batch) {
        $capture = new Capture();
        $adapter = new OtelLifecycle(transport: $capture);
        $options = options($adapter);
        $options->model = new class implements Model {
            public function generate(Request $request): Response
            {
                return new Response(Message::assistant('', [
                    new ToolCall('one', 'echo', ['text' => 'first']),
                    new ToolCall('two', 'echo', ['text' => 'second']),
                ]));
            }
        };
        $options->policy = new class implements PolicyHook {
            private int $tools = 0;

            public function authorize(Action $action): Decision
            {
                return new Decision($action->kind !== 'tool.invoke' || ++$this->tools < 2);
            }
        };
        $invocations = 0;
        $options->tools->register(new FuncTool('echo', 'Echo', static function () use (&$invocations): string {
            $invocations++;
            return 'ok';
        }));
        if ($batch) {
            $options->batchToolInvoker = static function () use (&$invocations): array {
                $invocations++;
                return [];
            };
        }
        try {
            (new Agent($options))->run(new Session('s'), 'p');
            throw new \RuntimeException('expected second preparation denial');
        } catch (PraxoException $error) {
            check($error->praxoCode === 'AGENT_POLICY_DENIED', 'tool policy primary');
        }
        $adapter->flush();
        $actions = array_values(array_filter($capture->spans(), static fn (array $s): bool => $s['name'] === 'tool.invoke'));
        check(count($actions) === 2, 'all prepared actions closed after later denial');
        check($invocations === 0, 'preparation denial causes zero effects');
        foreach ($actions as $action) {
            check(attributes($action['attributes'])['praxo.outcome'] === 'policy-denied', 'prepared action terminal');
        }
        check(count(array_filter($capture->spans(), static fn (array $s): bool => $s['name'] === 'tool.attempt')) === 0,
            'no attempts fabricated for unexecuted tools');
    }

    $capture = new Capture();
    $adapter = new OtelLifecycle(transport: $capture);
    $options = options($adapter);
    $options->middleware = [new class extends BaseMiddleware {
        public function beforeTool(MiddlewareToolCall $call): void
        {
            $call->skip = true;
            $call->result = 'middleware result';
        }
    }];
    check((new Agent($options))->run(new Session('s'), 'p')->output === 'result-private', 'middleware skip success');
    $adapter->flush();
    check(count(array_filter($capture->spans(), static fn (array $s): bool => $s['name'] === 'tool.invoke')) === 1,
        'skipped tool retains logical action');
    check(count(array_filter($capture->spans(), static fn (array $s): bool => $s['name'] === 'tool.attempt')) === 0,
        'middleware skip has no attempt');
}
