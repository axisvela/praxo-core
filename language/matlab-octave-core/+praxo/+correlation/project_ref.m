function result = project_ref(ref)
result = struct('source', ref.source, 'type', ref.type, 'id', ref.id);
if isfield(ref, 'version')
    result.version = ref.version;
end
end
