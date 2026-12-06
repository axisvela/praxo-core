function runner = candidate_runner(options)
runner = @run;
    function result = run(prompt, sessionId)
        if nargin < 2
            sessionId = [];
        end
        source = options;
        if isa(source, 'function_handle')
            source = source();
        end
        result = praxo.candidate_run(source, prompt, sessionId);
    end
end
