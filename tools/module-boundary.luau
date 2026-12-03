--!strict

local config = require("./checks-config")
local create = require("@verify/src/checks/boundary-lint")
return create({ config.boundary })
