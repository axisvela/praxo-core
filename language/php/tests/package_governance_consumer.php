<?php

declare(strict_types=1);

$autoload = getenv('PRAXO_PACKAGE_AUTOLOAD');
if (!is_string($autoload) || $autoload === '' || !is_file($autoload)) {
    fwrite(STDERR, "missing packaged autoload\n");
    exit(2);
}
require $autoload;

use Praxo\Core\Action;
use Praxo\Core\Agent;
use Praxo\Core\AgentOptions;
use Praxo\Core\Decision;
use Praxo\Core\ExecutionControls;
use Praxo\Core\FuncTool;
use Praxo\Core\Message;
use Praxo\Core\Model;
use Praxo\Core\PolicyHook;
use Praxo\Core\PraxoException;
use Praxo\Core\Request;
use Praxo\Core\Response;
use Praxo\Core\Roles;
use Praxo\Core\Session;
use Praxo\Core\ToolCall;
use Praxo\Core\ToolRegistry;

final class PackagedGovernanceModel implements Model
{
    public function __construct(private string $target)
    {
    }

    public function generate(Request $request): Response
    {
        $last = $request->messages[count($request->messages) - 1];
        if ($last->role === Roles::TOOL) {
            return new Response(Message::assistant('recorded'));
        }
        return new Response(Message::assistant('', [
            new ToolCall('record-1', 'record', ['target' => $this->target]),
        ]));
    }
}

final class PackagedGovernancePolicy implements PolicyHook
{
    public function authorize(Action $action): Decision
    {
        return match ($action->kind) {
            'model.generate' => Decision::allow('model generation'),
            'tool.invoke' => $action->toolName === 'record'
                && ($action->arguments['target'] ?? null) === 'public'
                ? Decision::allow('public target')
                : Decision::deny('only the public target is permitted'),
            default => Decision::deny('unsupported action'),
        };
    }
}

function packagedScenario(string $target): array
{
    $effects = 0;
    $registry = new ToolRegistry();
    $registry->register(new FuncTool('record', 'Record a target.', static function (array $arguments) use (&$effects): array {
        $effects++;
        return ['output' => 'recorded'];
    }));
    $options = new AgentOptions(new PackagedGovernanceModel($target));
    $options->tools = $registry;
    $options->policy = new PackagedGovernancePolicy();
    try {
        $result = (new Agent($options, new ExecutionControls(['record'])))
            ->run(new Session('packaged-' . $target), 'Record the requested target.');
        return [$result->output, $effects, null];
    } catch (PraxoException $error) {
        return ['', $effects, $error];
    }
}

$packageRoot = realpath(dirname($autoload));
$source = realpath((new ReflectionClass(Agent::class))->getFileName());
if ($packageRoot === false || $source === false
    || !str_starts_with($source, $packageRoot . DIRECTORY_SEPARATOR)) {
    fwrite(STDERR, "agent was not loaded from the packaged artifact\n");
    exit(1);
}

[$output, $effects, $error] = packagedScenario('public');
if ($error !== null || $output !== 'recorded' || $effects !== 1) {
    fwrite(STDERR, "packaged allow failed: effects={$effects} error={$error?->getMessage()}\n");
    exit(1);
}

[, $effects, $error] = packagedScenario('private');
if ($error === null || $error->praxoCode !== 'AGENT_POLICY_DENIED' || $effects !== 0) {
    fwrite(STDERR, "packaged deny failed: effects={$effects} error={$error?->getMessage()}\n");
    exit(1);
}

echo "packaged governance allow/deny passed\n";
