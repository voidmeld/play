return {
  version = 5,
  dependencies = {},
  devDependencies = {
    compose = "compose@v0.9.2",
    facet = "facet@v0.22.23",
    verify = "verify@v0.21.1",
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
    ["compose@v0.9.2"] = {
      installPath = "@pkg/compose--github-a04f32d297dd9cf9c6e1182bab94cee63dc6e2138951f625c4f86ec371008fee@17982ea019f4c4471cf90975b3f301733258fb44e9a63231bd94a131b12c4e47/.",
      name = "compose",
      rev = "v0.9.2",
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
    ["verify@v0.21.1"] = {
      installPath = "@pkg/verify--github-9b95307317cbb8ffea90a54d89adef426bcfff213e68a31456b46de292b7e2b6@73481d44b1ca591cbcc26dc901d53c942b4bc5abe585b736977be658396bfd60/.",
      name = "verify",
      rev = "v0.21.1",
      source = "https://github.com/voidmeld/verify",
      sourceKind = "github",
      dependencies = {},
    },
  },
}
