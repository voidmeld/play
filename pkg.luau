--!strict

return {
	package = {
		name = "voidmeld/play",
		version = "0.1.0",
		files = {
			"/src/**",
			"/tools/fixtures/**",
			"/docs/**",
			"/.agents/skills/play/**",
			"/README.md",
			"/CHANGELOG.md",
			"/LICENSE",
			"!*.verify.luau",
		},
		metadata = {
			description = "Reusable persistent-world game systems for Roblox, written in strict Luau.",
			license = "MIT",
			repository = "https://github.com/voidmeld/play",
			exports = {
				kernel = "src/kernel",
				core = "src/core/<family>",
				roblox = "src/roblox/<adapter>",
			},
		},
		dev_dependencies = {
			verify = {
				sourceKind = "github",
				source = "https://github.com/voidmeld/verify",
				rev = "1685fa877bc483f8f9a4164d41cfa94682abd15f",
			},
			compose = {
				sourceKind = "github",
				source = "https://github.com/voidmeld/compose",
				rev = "a45a71b7ad5e661d873b8237c52ba2781898196e",
			},
			facet = {
				sourceKind = "github",
				source = "https://github.com/josha/Facet",
				rev = "c5b23ad0b2293e4b82a091fffa41b75f6135db8e",
			},
		},
	},
}
