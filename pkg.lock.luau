return {
  version = 5,
  dependencies = {},
  devDependencies = {
    compose = "compose@v0.12.3",
    facet = "facet@v0.26.1",
    verify = "verify@v0.27.1",
  },
  packages = {
    ["compose@v0.12.3"] = {
      installPath = "@pkg/compose--github-a04f32d297dd9cf9c6e1182bab94cee63dc6e2138951f625c4f86ec371008fee@546604bc8ab2ee14189d03a9d2cda321b90d814d7b1016134a37b83f29b85534/.",
      name = "compose",
      rev = "v0.12.3",
      source = "https://github.com/voidmeld/compose",
      sourceKind = "github",
      dependencies = {},
    },
    ["facet@v0.26.1"] = {
      installPath = "@pkg/Facet--github-e319eee60319a6717fd1d8179458ec97261488d70312903242dd6c00c98bf719@555e6ee7ed0851c534231460bd5667a8f27a4b6f9afcf7a2b144a55a83a7b8fd/src",
      name = "facet",
      rev = "v0.26.1",
      source = "https://github.com/josha/Facet",
      sourceKind = "github",
      dependencies = {
        compose = "compose@v0.12.3",
      },
    },
    ["verify@v0.27.1"] = {
      installPath = "@pkg/verify--github-9b95307317cbb8ffea90a54d89adef426bcfff213e68a31456b46de292b7e2b6@2085e8f319753fcf80a9ca011d57ac8b551f8f90e7b044ba5b9c57e66e369586/.",
      name = "verify",
      rev = "v0.27.1",
      source = "https://github.com/voidmeld/verify",
      sourceKind = "github",
      dependencies = {},
    },
  },
}
