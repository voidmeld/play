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
			verify = "./.lpm/verify@v0.27.1",
			compose = "./.lpm/compose@v0.12.3",
			facet = "./.lpm/facet@v0.26.1",
		},
	},
}
