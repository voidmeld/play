--!strict

local Bdd = require("@verify/src/bdd")
local Layout = require("./profile-layout")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

type Stored = Layout.Stored

local function sample(): Stored
	return {
		lock = { sessionId = "server-a", lockExpiry = 40 },
		revision = 3,
		data = { schemaVersion = 1, coins = 5 },
		ext = { region = "north" },
	}
end

local function flat(change: ((row: Value.Raw) -> ())?): Layout.Layout
	return {
		read = function(raw: unknown): (Stored?, string?)
			local row = Value.raw(raw)
			if row == nil then
				return nil, "record_invalid"
			end
			local revision = Value.whole(row.revision, 1, 1000)
			return {
				lock = {
					sessionId = Value.nonempty(row.session) and tostring(row.session) or nil,
					lockExpiry = tonumber(row.expiry) or 0,
				},
				revision = revision,
				data = row.data,
				ext = row.ext,
			},
				nil
		end,
		write = function(stored: Stored): unknown
			local row: Value.Raw = {
				session = stored.lock.sessionId,
				expiry = stored.lock.lockExpiry,
				revision = stored.revision,
				data = stored.data,
				ext = stored.ext,
			}
			if change ~= nil then
				change(row)
			end
			return row
		end,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("persistence profile layout", function()
		it("seals and opens the versioned envelope with its lock, revision, data and extension", function()
			local sealed = assert(Layout.seal(Layout.envelope, sample()))
			expect(sealed):toEqual({
				kind = "play.profile",
				version = 1,
				lock = { sessionId = "server-a", lockExpiry = 40 },
				revision = 3,
				data = { schemaVersion = 1, coins = 5 },
				ext = { region = "north" },
			})
			expect(Layout.open(Layout.envelope, sealed)):toEqual(sample())
			expect(Layout.inspect(sealed)):toEqual({ kind = "play.profile", version = 1 })
			expect(Layout.inspect({ coins = 5 })):toBeNil()
			expect(Layout.KIND):toBe("play.profile")
			expect(Layout.FORMAT):toBe(1)
		end)

		it("refuses values that are not an envelope, a newer envelope and a malformed one", function()
			local function reason(raw: unknown): string?
				local opened, refusal = Layout.open(Layout.envelope, raw)
				expect(opened):toBeNil()
				return refusal
			end
			expect(reason({ coins = 5 })):toBe("record_foreign")
			expect(reason("text")):toBe("record_foreign")
			expect(reason({ kind = "play.profile", version = 2, lock = {}, revision = 1, data = {} })):toBe(
				"envelope_unsupported"
			)
			expect(reason({ kind = "play.profile", version = 1, lock = {}, revision = 1, data = {}, extra = true })):toBe(
				"record_invalid"
			)
			expect(reason({ kind = "play.profile", version = 1, lock = {}, revision = 0, data = {} })):toBe(
				"record_invalid"
			)
			expect(reason({ kind = "play.profile", version = 1, lock = {}, revision = 1, data = 5 })):toBe(
				"record_invalid"
			)
			expect(reason({ kind = "play.profile", version = 1, lock = {}, revision = 1, data = {}, ext = 5 })):toBe(
				"record_invalid"
			)
		end)

		it("accepts a custom layout only when every stored part survives a round trip", function()
			local kept = assert(Layout.seal(flat(nil), sample()))
			expect(kept):toEqual({
				session = "server-a",
				expiry = 40,
				revision = 3,
				data = { schemaVersion = 1, coins = 5 },
				ext = { region = "north" },
			})
			local faults: { [string]: (row: Value.Raw) -> () } = {
				session = function(row: Value.Raw)
					row.session = "server-b"
				end,
				released = function(row: Value.Raw)
					row.session = nil
				end,
				expiry = function(row: Value.Raw)
					row.expiry = 41
				end,
				revision = function(row: Value.Raw)
					row.revision = 4
				end,
				data = function(row: Value.Raw)
					row.data = { schemaVersion = 1, coins = 6 }
				end,
				ext = function(row: Value.Raw)
					row.ext = { region = "south" }
				end,
				dropped = function(row: Value.Raw)
					row.ext = nil
				end,
			}
			local count = 0
			for _, change in faults do
				count += 1
				local sealed, refusal = Layout.seal(flat(change), sample())
				expect(sealed):toBeNil()
				expect(refusal):toBe("layout_invalid")
			end
			expect(count):toBe(7)
			local unrevised = assert(Layout.seal(
				flat(function(row: Value.Raw)
					row.revision = nil
				end),
				sample()
			))
			expect(Value.raw(unrevised)):toEqual({
				session = "server-a",
				expiry = 40,
				data = { schemaVersion = 1, coins = 5 },
				ext = { region = "north" },
			})
			local throwing: Layout.Layout = {
				read = function(_raw: unknown): (Stored?, string?)
					error("reader exploded", 0)
				end,
				write = function(_stored: Stored): unknown
					error("writer exploded", 0)
				end,
			}
			local none, failed = Layout.seal(throwing, sample())
			expect(none):toBeNil()
			expect(failed):toBe("layout_failed")
			local unread, why = Layout.open(throwing, {})
			expect(unread):toBeNil()
			expect(why):toBe("layout_failed")
			local empty: Layout.Layout = {
				read = flat(nil).read,
				write = function(_stored: Stored): unknown
					return nil
				end,
			}
			local nothing, unwritten = Layout.seal(empty, sample())
			expect(nothing):toBeNil()
			expect(unwritten):toBe("layout_failed")
		end)

		it("opens a stored value with or without a layout and refuses an envelope when none is given", function()
			local bare = assert(Layout.stored(nil, { coins = 5 }))
			expect(bare):toEqual({ lock = { lockExpiry = 0 }, data = { coins = 5 } })
			expect(assert(Layout.stored(nil, nil))):toEqual({ lock = { lockExpiry = 0 } })
			local sealed = assert(Layout.seal(Layout.envelope, sample()))
			local refused, reason = Layout.stored(nil, sealed)
			expect(refused):toBeNil()
			expect(reason):toBe("layout_required")
			expect(assert(Layout.stored(Layout.envelope, sealed))):toEqual(sample())
			expect(assert(Layout.stored(Layout.envelope, nil))):toEqual({ lock = { lockExpiry = 0 } })
			local foreign, why = Layout.stored(Layout.envelope, { coins = 5 })
			expect(foreign):toBeNil()
			expect(why):toBe("record_foreign")
			local odd: Layout.Layout = {
				read = function(_raw: unknown): (Stored?, string?)
					return nil, "anything"
				end,
				write = flat(nil).write,
			}
			local unknown, mapped = Layout.stored(odd, {})
			expect(unknown):toBeNil()
			expect(mapped):toBe("record_invalid")
			for reasonName in Layout.REFUSALS do
				expect(type(reasonName)):toBe("string")
			end
			expect(Layout.REFUSALS.layout_required):toBe(true)
			expect(table.isfrozen(Layout.REFUSALS)):toBe(true)
		end)

		it("seals a new profile at revision one without a lock, and tells a live lock from a lapsed one", function()
			expect(Layout.fresh(nil, { coins = 1 })):toEqual({ coins = 1 })
			expect(Layout.fresh(Layout.envelope, { coins = 1 })):toEqual({
				kind = "play.profile",
				version = 1,
				lock = { lockExpiry = 0 },
				revision = 1,
				data = { coins = 1 },
			})
			local broken, reason = Layout.fresh(
				flat(function(row: Value.Raw)
					row.data = {}
				end),
				{ coins = 1 }
			)
			expect(broken):toBeNil()
			expect(reason):toBe("layout_invalid")
			local live = sample()
			expect(Layout.held(live, 39)):toBe(true)
			expect(Layout.held(live, 40)):toBe(false)
			expect(Layout.held({ lock = { sessionId = nil, lockExpiry = 100 }, revision = 1, data = {}, ext = nil }, 0)):toBe(
				false
			)
		end)
	end)
end
