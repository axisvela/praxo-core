<?php

declare(strict_types=1);

require_once __DIR__ . '/Errors.php';
require_once __DIR__ . '/HeaderValue.php';
require_once __DIR__ . '/HttpResponseReader.php';
require_once __DIR__ . '/Json.php';
require_once __DIR__ . '/Internal/JsonSchemaShape.php';
require_once __DIR__ . '/Internal/PortablePatternState.php';
require_once __DIR__ . '/Internal/PortablePatternCodec.php';
require_once __DIR__ . '/Internal/PortablePatternParser.php';
require_once __DIR__ . '/Internal/PortablePattern.php';
require_once __DIR__ . '/Models.php';
require_once __DIR__ . '/Wire.php';
require_once __DIR__ . '/Runtime.php';
require_once __DIR__ . '/Middleware.php';
require_once __DIR__ . '/PiiRedactedSink.php';
require_once __DIR__ . '/AgentTypes.php';
require_once __DIR__ . '/ExecutionControls.php';
require_once __DIR__ . '/ExecutionFailure.php';
require_once __DIR__ . '/ExecutionRuntime.php';
require_once __DIR__ . '/AgentLifecycle.php';
require_once __DIR__ . '/Agent.php';
require_once __DIR__ . '/Retriever.php';
require_once __DIR__ . '/Delegation.php';
require_once __DIR__ . '/PluginProcessHost.php';
require_once __DIR__ . '/Adapters/OpenAICompatible.php';
require_once __DIR__ . '/Adapters/Anthropic.php';
require_once __DIR__ . '/Adapters/Gemini.php';
require_once __DIR__ . '/Adapters/MCP.php';
require_once __DIR__ . '/Adapters/MCPHttp.php';
require_once __DIR__ . '/Adapters/HarmovelaSink.php';
require_once __DIR__ . '/Adapters/OtelSink.php';
require_once __DIR__ . '/Adapters/OtelMetrics.php';
require_once __DIR__ . '/Adapters/Kelivela.php';
