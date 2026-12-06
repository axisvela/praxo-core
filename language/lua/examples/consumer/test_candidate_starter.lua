local script_dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\][^/\\]*$")) or "."
local starter = dofile(script_dir .. "/candidate_starter.lua")

starter.run()

print("lua candidate consumer tests passed")
