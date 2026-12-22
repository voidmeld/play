--!strict

local Motion = require("@play/src/roblox/npc-motion")

local home: Motion.Point = { x = 0, y = 7, z = 0 }
local target: Motion.Point = { x = 3, y = 99, z = 4 }
local observed: Motion.Observed = { position = { x = 0, z = 0 }, facing = { x = 0, z = -1 } }

local movement = Motion.movement(1e-6)
local projection = Motion.projection({ epsilon = 1e-4, facingEpsilon = 0.01, minimumDt = 0.001 })
local step = movement.moveToward(home, target, 2.5)
assert(step.x == 1.5 and step.y == 7 and step.z == 2)
assert(movement.insideLeash(home, 5, step))
local pose, changes = projection.plan(nil, observed, step, target, 0.1)
assert(changes.transform and pose.planarSpeed == 25)
local _, settled = projection.plan(pose, { position = pose.position, facing = pose.facing }, step, target, 0.1)
assert(not settled.transform)
local _, displaced = projection.plan(pose, observed, step, target, 0.1)
assert(displaced.transform)

assert(math.abs(pose.facing.x - 0.6) < 1e-9 and math.abs(pose.facing.z - 0.8) < 1e-9)
assert(not movement.insideLeash(home, 4, target))
assert(projection.groundedPivotY(20, 2, 0.5, 1) == 23.5)
assert(projection.anchoredSurfaceY(4, 2) == 4)
