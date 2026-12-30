--!strict

return {
	luau = {
		languageMode = "strict",
		typeErrors = true,
		lintErrors = true,
		aliases = {
			lute = "~/.lute/typedefs/1.0.1/lute",
			std = "~/.lute/typedefs/1.0.1/std",
			play = ".",
			verify = "./.lpm/verify@v0.35.0",
			compose = "./.lpm/compose@v0.15.2",
			facet = "./.lpm/facet@v0.27.0",
		},
	},
}
