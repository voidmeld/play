return {
  version = 5,
  dependencies = {},
  devDependencies = {
    compose = "compose@v0.10.2",
    facet = "facet@v0.24.0",
    verify = "verify@v0.22.3",
  },
  packages = {
    ["compose@v0.10.2"] = {
      installPath = "@pkg/compose--github-a04f32d297dd9cf9c6e1182bab94cee63dc6e2138951f625c4f86ec371008fee@4a89056fffea03340c0e79741e018f5c3079b86fce4dd478c37acf6166264088/.",
      name = "compose",
      rev = "v0.10.2",
      source = "https://github.com/voidmeld/compose",
      sourceKind = "github",
      dependencies = {},
    },
    ["facet@v0.24.0"] = {
      installPath = "@pkg/Facet--github-e319eee60319a6717fd1d8179458ec97261488d70312903242dd6c00c98bf719@9698b8274e7c6bb0bdb5815914205260d6f943b20ff7d293f50e4508fe29f758/src",
      name = "facet",
      rev = "v0.24.0",
      source = "https://github.com/josha/Facet",
      sourceKind = "github",
      dependencies = {
        compose = "compose@v0.10.2",
      },
    },
    ["verify@v0.22.3"] = {
      installPath = "@pkg/verify--github-9b95307317cbb8ffea90a54d89adef426bcfff213e68a31456b46de292b7e2b6@5d9c940cba10ece4892b10abba5fb3ea9791030037ba1c18c2be02e31a845414/.",
      name = "verify",
      rev = "v0.22.3",
      source = "https://github.com/voidmeld/verify",
      sourceKind = "github",
      dependencies = {},
    },
  },
}
