return {
  version = 5,
  dependencies = {},
  devDependencies = {
    compose = "compose@v0.15.2",
    facet = "facet@v0.27.0",
    verify = "verify@v0.35.0",
  },
  packages = {
    ["compose@v0.15.2"] = {
      installPath = "@pkg/compose--github-a04f32d297dd9cf9c6e1182bab94cee63dc6e2138951f625c4f86ec371008fee@b1ac741c8794cd8c90802a4ad47b19d6e395e31239eef46576bcd89db3d64cbc/.",
      name = "compose",
      rev = "v0.15.2",
      source = "https://github.com/voidmeld/compose",
      sourceKind = "github",
      dependencies = {},
    },
    ["facet@v0.27.0"] = {
      installPath = "@pkg/Facet--github-e319eee60319a6717fd1d8179458ec97261488d70312903242dd6c00c98bf719@345cbd54066919dea2ab1d45db541ad7f3c2d2f0796ae0b95544458b1789fca8/src",
      name = "facet",
      rev = "v0.27.0",
      source = "https://github.com/josha/Facet",
      sourceKind = "github",
      dependencies = {
        compose = "compose@v0.15.2",
      },
    },
    ["verify@v0.35.0"] = {
      installPath = "@pkg/verify--github-9b95307317cbb8ffea90a54d89adef426bcfff213e68a31456b46de292b7e2b6@c657986df9186235958a15d2abb0620fba605ae7b053625cc653cb51adcd6aae/.",
      name = "verify",
      rev = "v0.35.0",
      source = "https://github.com/voidmeld/verify",
      sourceKind = "github",
      dependencies = {},
    },
  },
}
