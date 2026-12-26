return {
  version = 5,
  dependencies = {},
  devDependencies = {
    compose = "compose@v0.11.0",
    facet = "facet@v0.25.3",
    verify = "verify@v0.25.0",
  },
  packages = {
    ["compose@v0.11.0"] = {
      installPath = "@pkg/compose--github-a04f32d297dd9cf9c6e1182bab94cee63dc6e2138951f625c4f86ec371008fee@51ac5f9fbf92fc2403bc0d5676c92b5999c2920cd521c818cd5f56c3e8cfe940/.",
      name = "compose",
      rev = "v0.11.0",
      source = "https://github.com/voidmeld/compose",
      sourceKind = "github",
      dependencies = {},
    },
    ["facet@v0.25.3"] = {
      installPath = "@pkg/Facet--github-e319eee60319a6717fd1d8179458ec97261488d70312903242dd6c00c98bf719@3f9f8e15fe80ecdee2dcf90f0abb3a467b3f6665adc312226251e0603e45a385/src",
      name = "facet",
      rev = "v0.25.3",
      source = "https://github.com/josha/Facet",
      sourceKind = "github",
      dependencies = {
        compose = "compose@v0.11.0",
      },
    },
    ["verify@v0.25.0"] = {
      installPath = "@pkg/verify--github-9b95307317cbb8ffea90a54d89adef426bcfff213e68a31456b46de292b7e2b6@ba1d14912f54674c8558db9a31c6e701dd52ae156cd58af79fc9ba6b15df83cd/.",
      name = "verify",
      rev = "v0.25.0",
      source = "https://github.com/voidmeld/verify",
      sourceKind = "github",
      dependencies = {},
    },
  },
}
