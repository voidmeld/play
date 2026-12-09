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
				rev = "f1d5f7686ba1d5fd6616d3e6338ceb0291526275",
			},
			compose = {
				sourceKind = "github",
				source = "https://github.com/voidmeld/compose",
				rev = "c688742b69cbece46f7bec3827e469f6b6ae443c",
			},
			facet = {
				sourceKind = "github",
				source = "https://github.com/josha/Facet",
				rev = "b62533a2e2c89a461f5151822eb032767f6fb774",
			},
		},
	},
}
