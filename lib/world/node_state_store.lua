local CURRENT_REVISION = 2
local MAX_CHANGES = 4294967295
local MAX_LABEL_BYTES = 128
local MAX_OWNER_BYTES = 64
local SCHEMA = "easier.crate"
local STATE_KEY = "easier:crate_state"

local function problem(code, path, expected)
    return {
        code = code,
        expected = expected,
        path = path,
    }
end

local function is_integer(value)
    return type(value) == "number" and value == value and
        value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

local function semantic_copy(state)
    if type(state) ~= "table" or getmetatable(state) ~= nil then
        return nil, problem("semantic", "state", "plain crate state object")
    end
    local count = 0
    for key in next, state do
        if key ~= "changes" and key ~= "label" and key ~= "owner" then
            return nil, problem(
                "semantic",
                "state[key]",
                "only changes, label, and owner"
            )
        end
        count = count + 1
    end
    if count ~= 3 then
        return nil, problem(
            "semantic",
            "state",
            "exact changes, label, and owner fields"
        )
    end

    local changes = rawget(state, "changes")
    if not is_integer(changes) or changes < 0 or changes > MAX_CHANGES then
        return nil, problem(
            "semantic",
            "state.changes",
            "integer from 0 through 4294967295"
        )
    end
    local label = rawget(state, "label")
    if type(label) ~= "string" or #label < 1 or #label > MAX_LABEL_BYTES then
        return nil, problem(
            "semantic",
            "state.label",
            "string from 1 through 128 bytes"
        )
    end
    local owner = rawget(state, "owner")
    if type(owner) ~= "string" or #owner > MAX_OWNER_BYTES then
        return nil, problem(
            "semantic",
            "state.owner",
            "string at most 64 bytes"
        )
    end
    return {
        changes = changes,
        label = label,
        owner = owner,
    }
end

local function migrate_revision_one(state)
    if type(state) ~= "table" or getmetatable(state) ~= nil then
        error("invalid revision one state", 0)
    end
    local count = 0
    for key in next, state do
        if key ~= "label" and key ~= "owner" then
            error("invalid revision one field", 0)
        end
        count = count + 1
    end
    local label = rawget(state, "label")
    local owner = rawget(state, "owner")
    if count ~= 2 or type(label) ~= "string" or
        #label < 1 or #label > MAX_LABEL_BYTES or
        type(owner) ~= "string" or #owner > MAX_OWNER_BYTES then
        error("invalid revision one semantics", 0)
    end
    return {
        changes = 0,
        label = label,
        owner = owner,
    }
end

return function(core, state_codec)
    local state_store = {}

    function state_store.create(options)
        if type(options) ~= "table" or getmetatable(options) ~= nil or
            type(options.consumer) ~= "string" or options.consumer == "" or
            type(options.node_name) ~= "string" or options.node_name == "" or
            type(options.initial_label) ~= "string" or
            #options.initial_label < 1 or
            #options.initial_label > MAX_LABEL_BYTES then
            error("node_state_store: invalid create options", 2)
        end
        local codec = state_codec.create({
            migrations = { [1] = migrate_revision_one },
            parse_json = core.parse_json,
            revision = CURRENT_REVISION,
            schema = SCHEMA,
            write_json = core.write_json,
        })
        local store = {}

        local function get_metadata(position)
            local read, metadata = pcall(core.get_meta, position)
            if not read then
                return nil, problem(
                    "metadata",
                    "position",
                    "readable node metadata"
                )
            end
            return metadata
        end

        local function read_serialized(position)
            local metadata, metadata_problem = get_metadata(position)
            if not metadata then
                return nil, nil, metadata_problem
            end
            local read, serialized = pcall(
                metadata.get_string,
                metadata,
                STATE_KEY
            )
            if not read or type(serialized) ~= "string" then
                return nil, nil, problem(
                    "metadata",
                    "state",
                    "readable serialized state"
                )
            end
            return metadata, serialized
        end

        function store.commit(position, state)
            local copy, semantic_problem = semantic_copy(state)
            if not copy then
                return nil, semantic_problem
            end
            local serialized, encode_problem = codec:encode(copy)
            if not serialized then
                return nil, encode_problem
            end
            local metadata, metadata_problem = get_metadata(position)
            if not metadata then
                return nil, metadata_problem
            end
            local written = pcall(
                metadata.set_string,
                metadata,
                STATE_KEY,
                serialized
            )
            if not written then
                return nil, problem(
                    "metadata",
                    "state",
                    "successful metadata write"
                )
            end
            local marked = pcall(
                metadata.mark_as_private,
                metadata,
                STATE_KEY
            )
            if not marked then
                return nil, problem(
                    "metadata",
                    "state",
                    "private metadata marker"
                )
            end
            return true
        end

        function store.load(position)
            local _, serialized, read_problem = read_serialized(position)
            if read_problem then
                return nil, read_problem
            end
            if serialized == "" then
                return nil, problem(
                    "missing_state",
                    "state",
                    "initialized crate state"
                )
            end
            local decoded, details = codec:decode(serialized)
            if not decoded then
                return nil, details
            end
            local state, semantic_problem = semantic_copy(decoded)
            if not state then
                return nil, semantic_problem
            end
            if details.migrated then
                local committed, commit_problem = store.commit(position, state)
                if not committed then
                    return nil, commit_problem
                end
            end
            return state, details
        end

        function store.initialize(position)
            local _, serialized, read_problem = read_serialized(position)
            if read_problem then
                return nil, read_problem
            end
            if serialized ~= "" then
                return store.load(position)
            end
            local state = {
                changes = 0,
                label = options.initial_label,
                owner = "",
            }
            local committed, commit_problem = store.commit(position, state)
            if not committed then
                return nil, commit_problem
            end
            return state, {
                from_revision = CURRENT_REVISION,
                migrated = false,
                revision = CURRENT_REVISION,
            }
        end

        return store
    end

    return state_store
end
