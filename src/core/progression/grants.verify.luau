--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./grants")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

local function curve(abilities: { number }, levels: { number }): { Module.Grant }
	local out: { Module.Grant } = {}
	for i, a in abilities do
		out[i] = { abilityId = "ability" .. a, level = levels[i] }
	end
	return out
end
local function legacyKits(): Module.ProductionRegistry
	local rel = { 1, 3, 5, 7, 10 }
	return {
		class02 = curve({ 1, 2, 3, 4, 5 }, { 1, 2, 3, 4, 5 }),
		class06 = curve({ 1, 2, 4, 3, 5 }, rel),
		class05 = curve({ 6, 7, 8, 9, 10 }, rel),
		class08 = curve({ 11, 12, 13, 14, 15 }, rel),
		class04 = curve({ 11, 12, 13, 14, 15 }, rel),
		class03 = curve({ 11, 12, 13, 14, 15 }, rel),
	}
end
local KITS = legacyKits()
local G = Module.grants({ slotCount = 5, maxLevel = 10, kits = KITS })
local REL = curve({ 11, 12, 13, 14, 15 }, { 1, 3, 5, 7, 10 })
local IDS = {
	"class01",
	"class02",
	"class03",
	"class04",
	"class05",
	"class06",
	"class07",
	"class08",
	"extra1",
	"extra2",
	"extra3",
	"extra4",
}
type Authority = { grantsByClass: Module.ProductionRegistry }
local function cloneAuth(v: { Authority }): { Authority }
	local out: { Authority } = {}
	for i, a in v do
		local reg: Module.ProductionRegistry = {}
		for id, rows in a.grantsByClass do
			local c: { Module.Grant } = {}
			for j, r in rows do
				c[j] = table.clone(r)
			end
			reg[id] = c
		end
		out[i] = { grantsByClass = reg }
	end
	return out
end
local function canonical(): { Authority }
	local out: { Authority } = { { grantsByClass = {} }, { grantsByClass = {} }, { grantsByClass = {} } }
	for i, id in IDS do
		local gs: { Module.Grant } = {}
		for lv = 1, 5 do
			gs[lv] = { abilityId = id .. "_" .. lv, level = lv }
		end
		if id == "class02" then
			for j, r in KITS.class02 do
				gs[j] = table.clone(r)
			end
		end
		local b = if id == "class02" or id == "class01" then 1 elseif id == "class07" then 3 else (i % 3) + 1
		out[b].grantsByClass[id] = gs
	end
	return out
end
local function rev<T>(vs: { T }): { T }
	local out: { T } = {}
	for i = #vs, 1, -1 do
		out[#out + 1] = vs[i]
	end
	return out
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local eqs = Spec.is
	local function failC(auth: { Authority }, expected: { string }, frag: string)
		local r, hit = G.compileProductionRegistry(auth, expected), false
		for _, p in r.problems do
			hit = hit or string.find(p, frag, 1, true) ~= nil
		end
		eqs(r.ok, false, r.registry, nil, hit, true)
	end
	local function badRel(slot: number, id: string, level: number, msg: string)
		local c = table.clone(REL)
		c[slot] = { abilityId = id, level = level }
		expect(G.problemsFor(c, "release")[1]):toBe(msg)
	end
	it("builds a trained kit in unlock order without reordering its source", function()
		local lessons = {
			{ abilityId = "ability4", requiredLevel = 4 },
			{ abilityId = "ability3", requiredLevel = 3 },
			{ abilityId = "ability2", requiredLevel = 3 },
			{ abilityId = "ability1", requiredLevel = 2 },
		}
		local ids, ranks = Module.trainedKit(lessons, 3)
		local empty, un = Module.trainedKit(lessons, 1)
		expect(ids):toEqual({ "ability1", "ability2", "ability3" })
		expect(ranks):toEqual({ ability1 = 1, ability2 = 1, ability3 = 1 })
		eqs(lessons[1].abilityId, "ability4", #empty, 0, next(un), nil)
	end)
	describe("AbilityGrants", function()
		it("holds the live slice kit and every authored release kit", function()
			expect(G.forClass("class02")):toEqual(KITS.class02)
			expect(Spec.keys(G.CLASS_KITS)):toEqual({ "class02", "class03", "class04", "class05", "class06", "class08" })
			eqs(G.SLOT_COUNT, 5, G.MAX_LEVEL, 10, G.forClass("unknown"), nil)
		end)
		it("compiles all twelve canonical production curves without copying them into shared source", function()
			local source = canonical()
			local r = G.compileProductionRegistry(source, IDS)
			local reg, n = assert(r.registry), 0
			eqs(r.ok, true, #r.problems, 0)
			for _, id in IDS do
				n += 1
				expect(reg[id]):toEqual(
					source[1].grantsByClass[id] or source[2].grantsByClass[id] or source[3].grantsByClass[id]
				)
				expect(G.problemsForClassSchema(reg[id])):toEqual({})
			end
			expect(n):toBe(12)
		end)
		it("fails closed on malformed grants, a missing class, and a duplicate provider", function()
			local m, replay, miss, dup = canonical(), canonical(), canonical(), canonical()
			m[1].grantsByClass.class02[3].abilityId = ""
			local before = cloneAuth(m)
			failC(m, IDS, "abilityId must be a nonempty string")
			expect(m):toEqual(before)
			replay[1].grantsByClass.class02[3].abilityId = replay[1].grantsByClass.class02[2].abilityId
			miss[1].grantsByClass.class02, dup[2].grantsByClass.class02 = nil, cloneAuth(dup)[1].grantsByClass.class02
			failC(replay, IDS, 'class "class02" repeats abilityId "ability2"')
			failC(miss, IDS, 'class "class02" is missing a provider')
			failC(dup, IDS, 'class "class02" has 2 providers')
		end)
		it("fails closed on unexpected classes, duplicate expectations, and cross-class ability collisions", function()
			local u, dupIds, blank, col = canonical(), table.clone(IDS), table.clone(IDS), canonical()
			u[1].grantsByClass.intruder = cloneAuth(u)[1].grantsByClass.class02
			dupIds[#dupIds + 1], blank[1] = dupIds[1], ""
			col[1].grantsByClass.class01[1].abilityId = col[1].grantsByClass.class02[1].abilityId
			failC(u, IDS, 'unexpected class "intruder"')
			failC(canonical(), dupIds, "is repeated")
			failC(canonical(), blank, "expected class id must be a nonempty string")
			failC(col, IDS, 'abilityId "ability1" collides across classes class01,class02')
		end)
		it("rejects empty expectations, reordered curves, and every nonfinite level", function()
			failC(canonical(), {}, "expected class ids must not be empty")
			local r = canonical()
			local c2 = r[1].grantsByClass.class02
			c2[2], c2[3] = c2[3], c2[2]
			failC(r, IDS, "must unlock at level")
			for _, lv in { math.nan, math.huge, -math.huge } do
				local a = canonical()
				a[1].grantsByClass.class02[2].level = lv
				failC(a, IDS, "level must be a finite whole number")
			end
		end)
		it("keeps success and canonically sorted problems independent of authority and map order", function()
			expect(G.compileProductionRegistry(rev(canonical()), rev(IDS))):toEqual(
				G.compileProductionRegistry(canonical(), IDS)
			)
			local m = canonical()
			for _, a in m do
				local out: Module.ProductionRegistry = {}
				for _, k in rev(Spec.keys(a.grantsByClass)) do
					out[k] = a.grantsByClass[k]
				end
				a.grantsByClass = out
			end
			m[1].grantsByClass.class02[2].level, m[3].grantsByClass.class07[5].abilityId = math.huge, ""
			local f1 = G.compileProductionRegistry(m, IDS)
			local sorted = table.clone(f1.problems)
			table.sort(sorted)
			expect(f1):toEqual(G.compileProductionRegistry(rev(m), rev(IDS)))
			expect(f1.problems):toEqual(sorted)
		end)
		it("leaves inputs unchanged and returns deeply detached registries across calls", function()
			local a, ids = canonical(), table.clone(IDS)
			local a0, ids0 = cloneAuth(a), table.clone(ids)
			local r1 = assert(G.compileProductionRegistry(a, ids).registry)
			local r2 = assert(G.compileProductionRegistry(a, ids).registry)
			expect(a):toEqual(a0)
			expect(ids):toEqual(ids0)
			r1.class02[1].abilityId, r1.class02[2].level = "changed", 5
			expect(r1.class02[1].abilityId):toBe("changed")
			expect(a):toEqual(a0)
			expect(r2.class02):toEqual(a0[1].grantsByClass.class02)
		end)
		it("grants a kit progressively across ten levels", function()
			expect(G.grantedIds(REL, 1)):toEqual({ "ability11" })
			expect(G.grantedIds(REL, 4)):toEqual({ "ability11", "ability12" })
			expect(G.grantedIds(REL, 9)):toEqual({ "ability11", "ability12", "ability13", "ability14" })
			expect(G.grantedIds(REL, 10)):toEqual({ "ability11", "ability12", "ability13", "ability14", "ability15" })
		end)
		it("accepts the release curve and the shipped slice curve", function()
			expect(G.problemsFor(REL, "release")):toEqual({})
			expect(G.problemsFor(G.CLASS_KITS.class02, "slice")):toEqual({})
			for id, gs in G.CLASS_KITS do
				if id ~= "class02" then
					expect(G.problemsFor(gs, "release")):toEqual({})
				end
			end
		end)
		it("requires one grant at each of levels one through five in the class schema curve", function()
			local c = curve({ 1, 2, 3, 4, 5 }, { 1, 2, 3, 4, 5 })
			expect(G.problemsForClassSchema(c)):toEqual({})
			c[2] = { abilityId = "ability2", level = 1 }
			expect(G.problemsForClassSchema(c)[1]):toBe("class schema grant 2 must unlock at level 2")
			c[2], c[5] = { abilityId = "ability2", level = 2 }, { abilityId = "ability5", level = 4 }
			expect(G.problemsForClassSchema(c)[1]):toBe("class schema grant 5 must unlock at level 5")
		end)
		it("refuses a sixth slot, a repeat, a regression, and an out-of-range level", function()
			badRel(6, "extra", 10, "kit must grant exactly 5 abilities; found 6")
			badRel(3, "ability12", 5, 'grant 3 repeats abilityId "ability12"')
			badRel(4, "ability14", 2, "grant 4 lowers the unlock level below its predecessor")
			badRel(5, "ability15", 11, "grant 5 level must be a whole number within 1..10")
		end)
	end)
	it("uses supplied kits, slot count and level cap", function()
		local kit = { { abilityId = "first", level = 1 }, { abilityId = "last", level = 4 } }
		local law = Module.grants({ slotCount = 2, maxLevel = 4, kits = { custom = kit } })
		local reg = {
			{ grantsByClass = { custom = { { abilityId = "first", level = 1 }, { abilityId = "last", level = 2 } } } },
		}
		eqs(law.forClass("custom"), kit, law.forClass("class02"), nil, #law.problemsFor(kit, "release"), 0)
		eqs(
			law.problemsFor({ { abilityId = "first", level = 1 } }, "slice")[1],
			"kit must grant exactly 2 abilities; found 1"
		)
		expect(law.compileProductionRegistry(reg, { "custom" }).ok):toBe(true)
	end)
	it("returns a frozen grant rule set", function()
		expect(table.isfrozen(G)):toBe(true)
	end)
	local idx = G.indexOf(REL)
	describe("AbilityGrants", function()
		local simple: { { n: string, a: unknown, b: unknown } } = {
			{ n = "preserves every legacy class kit exactly", a = G.CLASS_KITS, b = legacyKits() },
			{
				n = "reads a level-one grant as an ungated slot",
				a = { G.gateFor(idx, "ability11") == nil, G.gateFor(idx, "ability12"), G.gateFor(idx, "ability15") },
				b = { true, 3, 10 },
			},
			{
				n = "leaves an ability the class does not govern ungated",
				a = { G.gateFor(idx, "unlisted_action") == nil, G.isGranted(idx, "unlisted_action", 1) },
				b = { true, true },
			},
			{
				n = "preserves the supplied fifth class vocabulary",
				a = G.CLASS_KITS.class05,
				b = curve({ 6, 7, 8, 9, 10 }, { 1, 3, 5, 7, 10 }),
			},
			{
				n = "refuses a slice curve dressed up as a release curve",
				a = G.problemsFor(G.CLASS_KITS.class02, "release"),
				b = { "a release curve must grant its final slot at level 10" },
			},
			{
				n = "refuses a kit that cannot be played at level one",
				a = G.problemsFor(curve({ 11, 12, 13, 14, 15 }, { 2, 3, 5, 7, 10 }), "release")[1],
				b = "the first kit slot must be granted at level 1",
			},
			{
				n = "refuses an unknown curve",
				a = G.problemsFor(REL, "talents"),
				b = { "unknown grant curve: talents" },
			},
		}
		for _, s in simple do
			it(s.n, function()
				expect(s.a):toEqual(s.b)
			end)
		end
	end)
end
