function test_agent_provider_results()
providers = {@praxo.openai_compatible, @praxo.anthropic_compatible, @praxo.gemini_compatible};
for provider_index = 1:numel(providers)
    step = 0;
    invoked = 0;
    provider = providers{provider_index};
    options = struct('baseUrl', 'https://example.test', 'model', 'test', ...
        'apiKey', 'key', 'transport', @transport);
    model = @(request) provider(request, options);
    tool = praxo.tool('echo', 'Echo', @invoke);
    result = praxo.agent_run('go', model, {tool});
    assert(isempty(result.errorCode));
    assert(strcmp(result.output, 'done'));
    assert(step == 2 && invoked == 1 && result.toolInvocations == 1);
    assert(isfield(result.messages{3}, 'toolId'));
    assert(~isfield(result.messages{3}, 'toolCallId'));
end
disp('test_agent_provider_results passed');

    function output = invoke(arguments)
        invoked = invoked + 1;
        assert(strcmp(field(arguments, 'text').value, 'hi'));
        output = praxo.json_make_string('tool output');
    end

    function response = transport(path, payload)
        step = step + 1;
        if step == 1
            if provider_index == 1
                body = '{"choices":[{"message":{"content":"","tool_calls":[{"id":"c1","type":"function","function":{"name":"echo","arguments":"{\"text\":\"hi\"}"}}]},"finish_reason":"tool_calls"}]}';
            elseif provider_index == 2
                body = '{"content":[{"type":"tool_use","id":"c1","name":"echo","input":{"text":"hi"}}],"stop_reason":"tool_use"}';
            else
                body = '{"candidates":[{"content":{"parts":[{"functionCall":{"name":"echo","args":{"text":"hi"}}}]},"finishReason":"STOP"}]}';
            end
        else
            assert(step == 2);
            if provider_index == 1
                messages = field(payload, 'messages').value;
                assert(strcmp(field(messages{3}, 'tool_call_id').value, 'c1'));
                assert(~isempty(strfind(field(messages{3}, 'content').value, 'tool output')));
                body = '{"choices":[{"message":{"content":"done"},"finish_reason":"stop"}]}';
            elseif provider_index == 2
                messages = field(payload, 'messages').value;
                blocks = field(messages{3}, 'content').value;
                assert(strcmp(field(blocks{1}, 'tool_use_id').value, 'c1'));
                assert(~isempty(strfind(field(blocks{1}, 'content').value, 'tool output')));
                body = '{"content":[{"type":"text","text":"done"}],"stop_reason":"end_turn"}';
            else
                messages = field(payload, 'contents').value;
                blocks = field(messages{3}, 'parts').value;
                response_node = field(blocks{1}, 'functionResponse');
                assert(strcmp(field(response_node, 'name').value, 'echo'));
                assert(~isempty(strfind(field(field(response_node, 'response'), 'result').value, 'tool output')));
                body = '{"candidates":[{"content":{"parts":[{"text":"done"}]},"finishReason":"STOP"}]}';
            end
        end
        response = struct('status', 200, 'body', praxo.parse_json(body));
    end
end

function value = field(node, key)
[value, found] = praxo.json_field(node, key);
assert(found);
end
