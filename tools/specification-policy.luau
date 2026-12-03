--!strict

local Consumer = require("@verify/src/consumer")
local create = require("@verify/src/checks/specification-lint")
return create(Consumer.generic, true)
