# Independent Lua Consumer

This module verifies an allow/deny governed tool path without local
replacements. The legacy starter uses `agent.run_agent`; the candidate starter
uses `praxo.candidate` with required Policy and explicit tool scope.

The current published pin is `0.11.0-1`; `0.12.0-1` is the prepared execution
`0.3.0` release.

```bash
luarocks install praxo-core 0.11.0-1
lua test_starter.lua
lua test_candidate_starter.lua
```

For a source checkout without LuaRocks:

```bash
lua test_starter.lua
lua test_candidate_starter.lua
```

To verify the packaged artifact in isolation, build the prepared rock into a
temporary tree, copy `candidate_starter.lua` and `test_candidate_starter.lua`
outside the repository, and run `test_candidate_starter.lua` with `LUA_PATH`
pointing only at that tree.

The starters use deterministic models. They do not prove live provider behavior,
authentic identity, durable approvals, or production readiness.
