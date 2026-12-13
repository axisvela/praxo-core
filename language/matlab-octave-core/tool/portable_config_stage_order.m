function order = portable_config_stage_order(stage)
table = {'parse', 'schema', 'semantics', 'binding', 'run'};
order = find(strcmp(table, stage), 1) - 1;
if isempty(order)
    order = 4;
end
end
