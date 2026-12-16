<?php

declare(strict_types=1);

namespace Praxo\Core;

final class PluginProcessConfig
{
    public function __construct(
        public string $pluginId,
        public string $path,
        public array $args = [],
        public ?string $token = null,
        public string $tokenEnvVar = 'PRAXOVELA_PLUGIN_TOKEN',
        public float $startTimeout = 10.0,
        public float $invokeTimeout = 30.0,
    ) {
    }
}

final class PluginCallException extends \RuntimeException
{
    public function __construct(public string $callCode, string $message = '')
    {
        parent::__construct($message !== '' ? $message : $callCode);
    }
}

final class PluginProcessHost
{
    private const PROTOCOL_VERSION = 1;
    private const CONTROL_SERVICE = 'host.control';
    private const MAX_FRAME = 8 << 20;

    private string $token;
    private mixed $process = null;
    private array $pipes = [];
    private int $seq = 0;
    private int $processId = 0;
    private bool $processGroup = false;
    private bool $active = false;

    public function __construct(private PluginProcessConfig $config)
    {
        if ($config->pluginId === '') {
            throw new PraxoException('PLUGIN_INVALID', 'plugin: PluginID is required');
        }
        if ($config->path === '') {
            throw new PraxoException('PLUGIN_INVALID', 'plugin: path is required');
        }
        $this->token = $config->token ?? bin2hex(random_bytes(32));
    }

    public function isActive(): bool
    {
        return $this->active;
    }

    public function start(): void
    {
        if ($this->process !== null) {
            throw new PraxoException('PLUGIN_INVALID', 'plugin: host already started');
        }
        $command = [$this->config->path, ...$this->config->args];
        if (PHP_OS_FAMILY === 'Linux' && is_executable('/usr/bin/setsid')) {
            $command = ['/usr/bin/setsid', ...$command];
            $this->processGroup = true;
        }
        $descriptors = [
            0 => ['pipe', 'r'],
            1 => ['pipe', 'w'],
            2 => ['file', PHP_OS_FAMILY === 'Windows' ? 'NUL' : '/dev/null', 'a'],
        ];
        $environment = [];
        foreach (['PATH', 'Path', 'SystemRoot', 'WINDIR', 'TEMP', 'TMP'] as $key) {
            $value = getenv($key);
            if ($value !== false) {
                $environment[$key] = $value;
            }
        }
        $environment[$this->config->tokenEnvVar] = $this->token;
        $process = proc_open($command, $descriptors, $pipes, null, $environment);
        if (!is_resource($process)) {
            throw new PraxoException('PLUGIN_START', 'plugin: start failed');
        }
        $this->process = $process;
        $this->pipes = $pipes;
        $status = proc_get_status($process);
        $this->processId = isset($status['pid']) ? (int) $status['pid'] : 0;
        try {
            $this->call(self::CONTROL_SERVICE, 'health', '', $this->config->startTimeout);
        } catch (\Throwable $error) {
            $this->stop();
            throw $error;
        }
        $this->active = true;
    }

    public function invoke(string $service, string $method, string $payload = ''): string
    {
        if (!$this->active) {
            throw new PluginCallException('NOT_ACTIVE', 'plugin: host is not active');
        }
        return $this->call($service, $method, $payload, $this->config->invokeTimeout);
    }

    public function stop(): void
    {
        if ($this->process === null) {
            return;
        }
        if ($this->active) {
            try {
                $this->call(self::CONTROL_SERVICE, 'shutdown', '', $this->config->invokeTimeout);
            } catch (\Throwable) {
            }
        }
        $this->active = false;
        foreach ($this->pipes as $pipe) {
            if (is_resource($pipe)) {
                fclose($pipe);
            }
        }
        $this->terminateProcess();
    }

    private function terminateProcess(): void
    {
        if ($this->process === null) {
            return;
        }
        if ($this->processGroup && $this->processId > 0 && function_exists('posix_kill')) {
            @posix_kill(-$this->processId, 9);
        } elseif (PHP_OS_FAMILY === 'Windows' && $this->processId > 0 && function_exists('exec')) {
            @exec('taskkill /PID ' . $this->processId . ' /T /F >NUL 2>&1');
        }
        if (is_resource($this->process)) {
            proc_terminate($this->process);
            proc_close($this->process);
        }
        $this->pipes = [];
        $this->process = null;
        $this->processId = 0;
        $this->processGroup = false;
    }

    private function abort(): void
    {
        $this->active = false;
        foreach ($this->pipes as $pipe) {
            if (is_resource($pipe)) {
                fclose($pipe);
            }
        }
        $this->terminateProcess();
    }

    private function call(string $service, string $method, string $payload, float $timeout): string
    {
        $this->seq++;
        $frame = [
            'id' => 'req-' . $this->seq,
            'version' => self::PROTOCOL_VERSION,
            'plugin_id' => $this->config->pluginId,
            'service' => $service,
            'method' => $method,
            'token' => $this->token,
            'payload' => base64_encode($payload),
        ];
        $line = Json::encode($frame) . "\n";
        if (strlen($line) > self::MAX_FRAME) {
            throw new PluginCallException('INVALID_REQUEST', 'plugin: request frame too large');
        }
        $deadline = microtime(true) + $timeout;
        stream_set_blocking($this->pipes[0], false);
        $offset = 0;
        while ($offset < strlen($line)) {
            $written = fwrite($this->pipes[0], substr($line, $offset));
            if ($written === false) {
                throw new PluginCallException('INTERNAL', 'plugin: write failed');
            }
            if ($written > 0) {
                $offset += $written;
                continue;
            }
            if (microtime(true) >= $deadline) {
                $this->abort();
                throw new PluginCallException('TIMEOUT', 'plugin: invocation timed out');
            }
            usleep(1000);
        }
        fflush($this->pipes[0]);
        stream_set_blocking($this->pipes[1], false);
        $responseLine = '';
        while (microtime(true) < $deadline) {
            $chunk = fgets($this->pipes[1], self::MAX_FRAME + 2);
            if ($chunk === false) {
                if (feof($this->pipes[1])) {
                    throw new PluginCallException('INTERNAL', 'plugin: process closed the stream');
                }
                usleep(1000);
                continue;
            }
            $responseLine .= $chunk;
            if (str_ends_with($responseLine, "\n")) {
                break;
            }
            if (strlen($responseLine) > self::MAX_FRAME) {
                $this->abort();
                throw new PluginCallException('INTERNAL', 'plugin: response frame too large');
            }
        }
        if (!str_ends_with($responseLine, "\n")) {
            $this->abort();
            throw new PluginCallException('TIMEOUT', 'plugin: invocation timed out');
        }
        $response = Json::decode($responseLine);
        if ((Json::string($response, 'id') ?? '') !== 'req-' . $this->seq) {
            throw new PluginCallException('INTERNAL', 'plugin: mismatched response id');
        }
        if (Json::get($response, 'ok') !== true) {
            $code = Json::string($response, 'code') ?? 'INTERNAL';
            $message = Json::string($response, 'message') ?? 'plugin: call failed';
            throw new PluginCallException($code, $message);
        }
        $encoded = Json::string($response, 'payload') ?? '';
        return $encoded === '' ? '' : (base64_decode($encoded, true) ?: '');
    }
}
