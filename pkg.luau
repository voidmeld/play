--!strict

return {
	package = {
		name = "voidmeld/play",
		version = "0.42.0",
		files = {
			"/src/**",
			"/tools/fixtures/**",
			"/docs/**",
			"/examples/**",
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
				rev = "v0.21.1",
			},
			compose = {
				sourceKind = "github",
				source = "https://github.com/voidmeld/compose",
				rev = "v0.9.2",
			},
			facet = {
				sourceKind = "github",
				source = "https://github.com/josha/Facet",
				rev = "v0.22.23",
			},
		},
	},
}
