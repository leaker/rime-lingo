-- Brings a word onto the first page when its keys are typed, for words the dictionary ranks
-- too low to be found there: RimeLingo's own names typed by their initials (`ly`, `lysrf`).
-- A scheme lists them as `rimelingo_names: {ly: 灵译}`.
--
-- Only a word the engine itself offers for the keys is moved, to the last place of the first
-- page; one already on that page stays where it is. It never comes first or second, however
-- short the page: those places belong to the words people type most. The candidate is the
-- dictionary's own, so picking it is learned like any other word.
local M = {}

-- How far down the list the word is looked for.
local reach = 600

function M.init(env)
    env.names = {}
    local map = env.engine.schema.config:get_map("rimelingo_names")
    if not map then return end
    for _, keys in ipairs(map:keys()) do
        local word = map:get_value(keys)
        if word then env.names[keys] = word:get_string() end
    end
end

function M.tags_match(segment, env)
    env.name = env.names[env.engine.context.input:sub(segment.start + 1, segment._end)]
    return env.name ~= nil
end

function M.func(input, env)
    local name, page = env.name, math.max(env.engine.schema.page_size, 3)
    local held = {}
    for candidate in input:iter() do
        if candidate.text == name or candidate:get_genuine().text == name then
            local place = math.min(#held + 1, page)
            for index = 1, place - 1 do yield(held[index]) end
            yield(candidate)
            for index = place, #held do yield(held[index]) end
            held = {}
            break
        end
        held[#held + 1] = candidate
        if #held >= reach then break end
    end
    for _, candidate in ipairs(held) do yield(candidate) end
    for candidate in input:iter() do yield(candidate) end
end

return M
