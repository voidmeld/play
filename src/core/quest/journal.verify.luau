--!strict

local Bdd = require("@verify/src/bdd")
local Journal = require("./journal")
local Verify = require("@verify/src/core")

local core = Journal.journal({
	version = 7,
	maxIdLength = 32,
	maxCharacterIdLength = 40,
	maxEventIdLength = 16,
	maxEvents = 2,
	maxQuests = 3,
	maxCounts = 2,
	maxStep = 5,
	maxCount = 10,
	eventPrefix = "receipt[",
	statuses = { Active = true, Done = true },
	claimableStatuses = { Active = true },
	receiptStatus = "Done",
	eventIdAllowed = function(id: string): boolean
		return string.match(id, "^event_%a+$") ~= nil
	end,
})
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("saved quest journal", function()
		it("round trips progress and semantic receipts through a literal namespace", function()
			local source = { q = { status = "Active", step = 1, counts = { objective = 2 } } }
			local record = assert(core.create("zone", "character", source, { event_a = true }))
			local stored = assert(core.storageQuests(record))
			expect(stored["receipt[event_a"].status):toBe("Done")
			local restored = assert(core.fromStorageQuests("zone", "character", stored, { q = true }))
			expect(restored.quests):toEqual(source)
			expect(restored.semanticEventIds):toEqual({ event_a = true })
			assert(restored.quests.q.counts ~= nil)
			restored.quests.q.counts.objective = 3
			expect(source.q.counts.objective):toBe(2)
			expect(record.version):toBe(7)
		end)
		it("refuses unsupported versions and malformed or over-budget progress", function()
			local bad, version = core.decode({ version = 8, zoneId = "zone", characterId = "character", quests = {} })
			expect(bad):toBeNil()
			expect(version):toBe("unsupported_version:8")
			local step = core.copyQuests({ q = { status = "Active", step = 6 } })
			local counts = core.copyQuests({ q = { status = "Active", step = 0, counts = { objective = 11 } } })
			expect(step):toBeNil()
			expect(counts):toBeNil()
			local record, reason = core.create(
				"zone",
				"character",
				{ a = { status = "Done", step = 0 }, b = { status = "Done", step = 0 } },
				{ event_a = true, event_b = true }
			)
			expect(record):toBeNil()
			expect(reason):toBe("too_many_quest_records")
		end)
		it("validates semantic receipt shape separately from quest progress", function()
			local identity = core.copySemanticEventIds({ private = true })
			local receipt = core.copySemanticEventIds({ event_a = false })
			expect(identity):toBeNil()
			expect(receipt):toBeNil()
			local record, reason = core.fromStorageQuests(
				"zone",
				"character",
				{ ["receipt[event_a"] = { status = "Active", step = 0 } },
				{}
			)
			expect(record):toBeNil()
			expect(reason):toBe("invalid_stored_semantic_event")
		end)
		it("requires known quest identities and counts for resumed active steps", function()
			local missing, reason = core.fromStorageQuests(
				"zone",
				"character",
				{ q = { status = "Active", step = 1 } },
				{ q = true }
			)
			expect(missing):toBeNil()
			expect(reason):toBe("quest_progress_counts_missing:q")
			local unknown, identity = core.fromStorageQuests(
				"zone",
				"character",
				{ q = { status = "Done", step = 0 } },
				{}
			)
			expect(unknown):toBeNil()
			expect(identity):toBe("unknown_quest_id:q")
			expect(core.key("a", "bc") == core.key("ab", "c")):toBe(false)
		end)
		it("refuses to store a journal it would refuse to load", function()
			local function stored(quests: unknown, known: { [string]: boolean }?): string?
				local record = assert(core.create("zone", "character", quests))
				local saved, reason = core.storageQuests(record, known)
				expect(saved):toBeNil()
				return reason
			end
			expect(stored({ q = { status = "Active", step = 1 } })):toBe("quest_progress_counts_missing:q")
			expect(stored({ q = { status = "Active", step = 5, counts = {} } })):toBe("quest_progress_counts_missing:q")
			expect(stored({
				y = { status = "Active", step = 2 },
				x = { status = "Active", step = 1 },
				z = { status = "Active", step = 3 },
			})):toBe("quest_progress_counts_missing:x")
			expect(stored({ ["receipt[event_a"] = { status = "Active", step = 0 } })):toBe(
				"reserved_quest_id:receipt[event_a"
			)
			expect(stored({ ["receipt[x"] = { status = "Done", step = 0 } })):toBe("reserved_quest_id:receipt[x")
			expect(stored({ q = { status = "Done", step = 0 } }, {})):toBe("unknown_quest_id:q")
			expect(stored({ q = { status = "Done", step = 0 } }, { other = true })):toBe("unknown_quest_id:q")
			expect(stored({ q = { status = "Done", step = 0 } }, { q = false })):toBe("unknown_quest_id:q")

			local kept = assert(core.create("zone", "character", {
				done = { status = "Done", step = 4 },
				fresh = { status = "Active", step = 0 },
				["receipt["] = { status = "Active", step = 1, counts = { objective = 0 } },
			}))
			local saved = assert(core.storageQuests(kept, { done = true, fresh = true, ["receipt["] = true }))
			local restored = assert(core.fromStorageQuests("zone", "character", saved))
			expect(restored.quests):toEqual(kept.quests)
			expect(restored.semanticEventIds):toEqual({})
		end)
		it("loads back every journal it agrees to store", function()
			local counted: { { [string]: number }? } = { nil, {}, { objective = 0 }, { objective = 2, other = 10 } }
			local agreed, declined = 0, 0
			for _, questId in { "q", "receipt[", "receipt[event_a", "receipt", "[" } do
				for _, status in { "Active", "Done" } do
					for step = 0, 2 do
						for index = 1, 4 do
							local quests = { [questId] = { status = status, step = step, counts = counted[index] } }
							local record = assert(core.create("zone", "character", quests, { event_b = true }))
							local saved, reason = core.storageQuests(record)
							if saved == nil then
								declined += 1
								expect(type(reason)):toBe("string")
								continue
							end
							agreed += 1
							local restored, refusal = core.fromStorageQuests("zone", "character", saved)
							assert(restored ~= nil, refusal)
							expect(restored.quests):toEqual(record.quests)
							expect(restored.semanticEventIds):toEqual({ event_b = true })
							expect((core.storageQuests(restored))):toEqual(saved)
						end
					end
				end
			end
			expect(agreed):toBe(80)
			expect(declined):toBe(40)
		end)
		it("repairs a stored step without counts only from counts the caller supplies", function()
			local stored: { [string]: Journal.QuestProgress } = {
				b = { status = "Active", step = 2 },
				a = { status = "Active", step = 1, counts = {} },
				["receipt[event_a"] = { status = "Done", step = 0 },
			}
			local asked: { string } = {}
			local seen: { Journal.QuestProgress } = {}
			local supplied = { objective = 4 }
			local function repair(questId: string, progress: Journal.QuestProgress): { [string]: number }?
				table.insert(asked, questId)
				table.insert(seen, progress)
				return if questId == "a" then { first = 0, second = 10 } else supplied
			end
			local record, reason = core.fromStorageQuests("zone", "character", stored, nil, repair)
			assert(record ~= nil, reason)
			expect(asked):toEqual({ "a", "b" })
			expect(seen):toEqual({ { status = "Active", step = 1 }, { status = "Active", step = 2 } })
			expect(table.isfrozen(seen[1])):toBe(true)
			expect(record.quests):toEqual({
				a = { status = "Active", step = 1, counts = { first = 0, second = 10 } },
				b = { status = "Active", step = 2, counts = { objective = 4 } },
			})
			expect(record.semanticEventIds):toEqual({ event_a = true })
			supplied.objective = 9
			assert(record.quests.b.counts ~= nil)
			expect(record.quests.b.counts.objective):toBe(4)
			expect(stored.b.counts):toBeNil()
			expect(stored.a.counts):toEqual({})

			local saved = assert(core.storageQuests(record))
			local again = assert(core.fromStorageQuests("zone", "character", saved))
			expect(again.quests):toEqual(record.quests)

			table.clear(asked)
			local sound = { q = { status = "Active", step = 1, counts = { objective = 1 } } }
			local intact = assert(core.fromStorageQuests("zone", "character", sound, { q = true }, repair))
			expect(asked):toEqual({})
			expect(intact.quests):toEqual(sound)
			local settled = { q = { status = "Done", step = 3 }, r = { status = "Active", step = 0 } }
			expect((core.fromStorageQuests("zone", "character", settled, nil, repair))):toEqual(
				assert(core.create("zone", "character", settled))
			)
			expect(asked):toEqual({})
		end)
		it(
			"refuses a stored row under the event prefix that is not a receipt without asking the repair hook",
			function()
				local asked: { string } = {}
				local function repair(questId: string, _progress: Journal.QuestProgress): { [string]: number }?
					table.insert(asked, questId)
					return { objective = 1 }
				end
				local rows: { unknown } = {
					{ status = "Active", step = 2, counts = { objective = 1 } },
					{ status = "Active", step = 2 },
					{ status = "Active", step = 0 },
					{ status = "Done", step = 1 },
					{ status = "Done", step = 0, counts = {} },
					true,
				}
				for _, row in rows do
					local stored = { ["receipt[event_a"] = row, q = { status = "Done", step = 0 } }
					local record, reason = core.fromStorageQuests("zone", "character", stored, nil, repair)
					expect(record):toBeNil()
					expect(reason):toBe("invalid_stored_semantic_event")
				end
				expect(asked):toEqual({})
				local receipt = { ["receipt[event_a"] = { status = "Done", step = 0 } }
				local read = assert(core.fromStorageQuests("zone", "character", receipt, nil, repair))
				expect(read.quests):toEqual({})
				expect(read.semanticEventIds):toEqual({ event_a = true })
				expect(asked):toEqual({})
			end
		)
		it("keeps the refusal when the caller supplies no usable counts", function()
			local stored = { b = { status = "Active", step = 2 }, a = { status = "Active", step = 1 } }
			local function refusal(repair: ((string, Journal.QuestProgress) -> { [string]: number }?)?): string?
				local record, reason = core.fromStorageQuests("zone", "character", stored, nil, repair)
				expect(record):toBeNil()
				return reason
			end
			expect(refusal(nil)):toBe("quest_progress_counts_missing:a")
			expect(refusal(function(_questId, _progress)
				return nil
			end)):toBe("quest_progress_counts_missing:a")
			expect(refusal(function(questId, _progress)
				return if questId == "a" then { objective = 1 } else nil
			end)):toBe("quest_progress_counts_missing:b")
			expect(refusal(function(_questId, _progress)
				return {}
			end)):toBe("quest_progress_counts_missing:a")
			expect(refusal(function(_questId, _progress)
				return { objective = 11 }
			end)):toBe("invalid_objective_count:a")
			expect(refusal(function(_questId, _progress)
				return { objective = 1.5 }
			end)):toBe("invalid_objective_count:a")
			expect(refusal(function(_questId, _progress)
				return { one = 1, two = 2, three = 3 }
			end)):toBe("too_many_counts:a")
			local unknown, identity = core.fromStorageQuests("zone", "character", stored, { b = true }, function()
				return { objective = 1 }
			end)
			expect(unknown):toBeNil()
			expect(identity):toBe("unknown_quest_id:a")
		end)
	end)
end
