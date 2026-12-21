return {
  version = 5,
  dependencies = {},
  devDependencies = {
    compose = "compose@v0.9.0",
    facet = "facet@v0.22.23",
    verify = "verify@v0.20.0",
  },
  packages = {
    ["compose@v0.8.12"] = {
      installPath = "@pkg/compose--github-a04f32d297dd9cf9c6e1182bab94cee63dc6e2138951f625c4f86ec371008fee@39fd93d1d086c48d7aeac26b3f3f0e96f9861d6c7b00a7df70abf093f2a57871/.",
      name = "compose",
      rev = "v0.8.12",
      source = "https://github.com/voidmeld/compose",
      sourceKind = "github",
      dependencies = {},
    },
    ["compose@v0.9.0"] = {
      installPath = "@pkg/compose--github-a04f32d297dd9cf9c6e1182bab94cee63dc6e2138951f625c4f86ec371008fee@804154a299a822408d869b0fb3ddf8f067488e71b1fc705dcf6aeb1e17959e15/.",
      name = "compose",
      rev = "v0.9.0",
      source = "https://github.com/voidmeld/compose",
      sourceKind = "github",
      dependencies = {},
    },
    ["facet@v0.22.23"] = {
      installPath = "@pkg/Facet--github-e319eee60319a6717fd1d8179458ec97261488d70312903242dd6c00c98bf719@c5df72e51719bfbb323b59d40a3351f2bf6b74f33d3ac54701409a8b834dd73e/src",
      name = "facet",
      rev = "v0.22.23",
      source = "https://github.com/josha/Facet",
      sourceKind = "github",
      dependencies = {
        compose = "compose@v0.8.12",
      },
    },
    ["verify@v0.20.0"] = {
      installPath = "@pkg/verify--github-9b95307317cbb8ffea90a54d89adef426bcfff213e68a31456b46de292b7e2b6@f8385526da05bdcc76869d8c973d0903aa37865660439f9dd95d9dfc95e48c96/.",
      name = "verify",
      rev = "v0.20.0",
      source = "https://github.com/voidmeld/verify",
      sourceKind = "github",
      dependencies = {},
    },
  },
}
