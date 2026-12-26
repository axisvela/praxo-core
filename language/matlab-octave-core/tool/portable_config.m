classdef portable_config
    methods (Static)
        function diagnostics = validate(data, allow_no_policy)
            if nargin < 2
                allow_no_policy = false;
            end
            try
                [document, status] = portable_config_parse_document(data);
            catch error
                diagnostics = portable_config_parse_diagnostic(error.identifier);
                return;
            end
            diagnostics = portable_config_schema(document);
            if status.null
                diagnostics = portable_config_append(diagnostics, 'schema',
                    'CONFIG_SCHEMA_INVALID', {}, 'null is not a supported value');
            end
            diagnostics = [diagnostics, portable_config_semantics(document, allow_no_policy)];
            if isfield(document, 'contractVersion') && ischar(document.contractVersion) && ...
                    ~strcmp(document.contractVersion, '0.3.0')
                diagnostics = portable_config_append(diagnostics, 'semantics', ...
                    'CONFIG_CONTRACT_UNSUPPORTED', {'contractVersion'}, ...
                    'legacy loader accepts only 0.3.0 documents');
            end
            if numel(diagnostics) > 1
                keys = cell(1, numel(diagnostics));
                for index = 1:numel(diagnostics)
                    keys{index} = sprintf('%d|%s|%s', ...
                        portable_config_stage_order(diagnostics(index).stage), ...
                        strjoin(diagnostics(index).path, '.'), ...
                        diagnostics(index).code);
                end
                [~, order] = sort(keys);
                diagnostics = diagnostics(order);
            end
        end

        function diagnostics = validate_file(path, allow_no_policy)
            if nargin < 2
                allow_no_policy = false;
            end
            diagnostics = portable_config.validate(fileread(path), allow_no_policy);
        end

        function result = load(data, bindings, allow_no_policy, max_steps_ceiling)
            if nargin < 3
                allow_no_policy = false;
            end
            if nargin < 4
                max_steps_ceiling = [];
            end
            diagnostics = portable_config.validate(data, allow_no_policy);
            if ~isempty(diagnostics)
                result = struct();
                result.ok = false;
                result.diagnostics = diagnostics;
                return;
            end
            [document, ~] = portable_config_parse_document(data);
            result = portable_config_assemble(document, bindings, ...
                allow_no_policy, max_steps_ceiling);
        end
    end
end
