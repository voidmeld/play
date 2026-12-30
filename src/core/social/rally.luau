--!strict
--!native

local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Shape = require("./shape")
local Value = require("../../kernel/value")

export type Row = {
	objectiveId: string,
	objectiveKind: string,
	titleId: string,
	landmarkId: string,
	zoneId: string,
	realmId: string,
	expiresAtSec: number,
}
export type Config = {
	maxRows: number,
	maxTime: number,
	maxId: number,
	kinds: { [string]: boolean },
	titles: { [string]: boolean },
	landmarks: { [string]: boolean },
	realms: { [string]: boolean },
	sharedRealm: string,
}
local FIELDS = Fields.set(
	"objectiveId",
	"objectiveKind",
	"titleId",
	"landmarkId",
	"zoneId",
	"realmId",
	"active",
	"expiresAtSec",
	"serverAuthored"
)

local need, known = Read.need, Read.known

local function sooner(left: Row, right: Row): boolean
	return if left.expiresAtSec == right.expiresAtSec
		then left.objectiveId < right.objectiveId
		else left.expiresAtSec < right.expiresAtSec
end

local Boards = {}

function Boards.rally(config: Config)
	return table.freeze({
		project = function(source: unknown, zone: unknown, realm: unknown, now: unknown): { Row }?
			local nowSec = Value.whole(now, 0, config.maxTime)
			if
				nowSec == nil
				or Value.opaque(zone, config.maxId) == nil
				or known(config.realms, realm) == nil
				or Value.dense(source, math.huge) == nil
			then
				return nil
			end
			return Shape.freezeDeep(Read.from(Value.raw(source), function(candidates): { Row }
				local rows: { Row } = {}
				local seen: { [string]: boolean } = {}
				for _, candidate in candidates do
					local raw = need(Value.record(candidate, FIELDS, true))
					local active, authored = need(Shape.boolean(raw.active)), need(Shape.boolean(raw.serverAuthored))
					local row: Row = {
						objectiveId = need(Value.opaque(raw.objectiveId, config.maxId)),
						objectiveKind = need(known(config.kinds, raw.objectiveKind)),
						titleId = need(known(config.titles, raw.titleId)),
						landmarkId = need(known(config.landmarks, raw.landmarkId)),
						zoneId = need(Value.opaque(raw.zoneId, config.maxId)),
						realmId = need(known(config.realms, raw.realmId)),
						expiresAtSec = need(Value.whole(raw.expiresAtSec, 0, config.maxTime)),
					}
					Read.check(not seen[row.objectiveId])
					seen[row.objectiveId] = true
					if
						authored
						and active
						and row.zoneId == zone
						and (row.realmId == realm or row.realmId == config.sharedRealm)
						and row.expiresAtSec > nowSec
					then
						table.insert(rows, row)
						if #rows == config.maxRows then
							break
						end
					end
				end
				table.sort(rows, sooner)
				return rows
			end))
		end,
	})
end

return table.freeze(Boards)
