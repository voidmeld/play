--!strict

local process = require("@std/process")

for _, path in
	{
		"tools/quickstart.luau",
		"tools/examples/input-bindings.luau",
		"tools/examples/thumbstick.luau",
		"tools/examples/character-leases.luau",
		"tools/examples/party-rewards.luau",
		"examples/resident-route/run.luau",
		"examples/dungeon-patrol/run.luau",
		"examples/wildlife-herd/run.luau",
		"examples/caravan/run.luau",
		"examples/guard-patrol/run.luau",
		"examples/skirmish/run.luau",
		"examples/rts/run.luau",
		"examples/turns/run.luau",
		"examples/world/run.luau",
	}
do
	local result = process.run({ "lute", "run", path })
	assert(result.ok, result.stdout .. result.stderr)
	print(result.stdout)
end
