--!strict

local Book = require("../../core/market/book")
local Locker = require("../../core/market/locker")
local Records = require("../social-records")
local Wallet = require("../../core/market/wallet")

export type BookResult = Records.Settled<Book.State, Book.Receipt>
export type BookService = {
	read read: (string, string) -> BookResult,
	read apply: (string, string, unknown) -> BookResult,
}
export type LockerResult = Records.Settled<Locker.State, Book.Receipt>
export type LockerService = {
	read read: (string, number) -> LockerResult,
	read apply: (string, number, unknown) -> LockerResult,
}
export type WalletAccess = {
	read read: () -> Wallet.State?,
	read write: (Wallet.State) -> boolean,
	read room: ((string) -> number)?,
}
export type Dependencies = {
	book: BookService,
	wallet: WalletAccess,
	clock: () -> number,
	newOpId: () -> string,
	lockers: LockerService?,
	characterId: string?,
}
export type Outcome = { ok: boolean, reason: string?, opId: string?, pending: boolean }
export type Service = {
	read consign: (string, string, number, number, string?) -> Outcome,
	read buy: (string, string, number, number, string?) -> Outcome,
	read cancel: (string, string, string) -> Outcome,
	read claimAll: (string, string) -> Outcome,
	read claimEvery: (string, { string }) -> Outcome,
	read heal: () -> Outcome,
}
export type WalletOps = {
	read beginConsign: (unknown, unknown, unknown, unknown, unknown, unknown, unknown?) -> Wallet.Result,
	read beginBuy: (unknown, unknown, unknown, unknown, unknown, unknown, unknown?) -> Wallet.Result,
	read refund: (unknown, unknown) -> Wallet.Result,
	read settleConsign: (unknown, unknown) -> Wallet.Result,
	read claim: (unknown, unknown, unknown, unknown?) -> Wallet.Result,
	read heal: (unknown, unknown, unknown, unknown) -> Wallet.Result,
}
export type Relief = {
	read receipts: number,
	read owners: number,
	read unclaimed: number,
	read listings: number,
}
export type Config = {
	read wallet: WalletOps,
	read receiptsFor: (unknown, unknown, unknown?) -> { Book.Receipt }?,
	read healRetentionSec: number,
	read claimBatch: number?,
	read relief: Relief?,
}
export type Host = { read create: (Dependencies?) -> (Service?, string?) }
export type BookCore = {
	read emptyState: (unknown, unknown, unknown) -> Book.State?,
	read projectState: (unknown) -> Book.State?,
	read apply: (unknown, unknown, unknown) -> Book.Result,
}
export type LedgerDependencies = {
	read store: Records.Store,
	read keyFor: (string, string) -> string,
	read clock: () -> number,
}
export type LockerCore = {
	read emptyState: (unknown, unknown) -> Locker.State?,
	read projectState: (unknown) -> Locker.State?,
	read apply: (unknown, unknown) -> Locker.Result,
}
export type LockerDependencies = {
	read store: Records.Store,
	read keyFor: (string, number) -> string,
	read clock: () -> number,
}

return table.freeze({})
