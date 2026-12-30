--!strict

local Books = require("../../core/market/book")
local SettlementHost = require("../market-settlement")
local Wallets = require("../../core/market/wallet")

type Outcome = SettlementHost.Outcome
export type Wallet = {
	read read: () -> Wallets.State?,
	read write: (Wallets.State) -> boolean,
	read room: (string) -> number,
}
type BookService = SettlementHost.BookService
type LockerService = SettlementHost.LockerService
export type Item<R> = {
	read id: string,
	read name: string,
	read rarity: R,
	read slot: string?,
	read levelReq: number?,
	read weaponFamily: string?,
	read armorFamily: string?,
	read classReq: { string }?,
	read sellValue: number?,
}
export type Items<R> = { read get: (string) -> Item<R>? }
export type Material = { id: string, label: string, npcFloor: number, npcCeiling: number }
export type Catalog = {
	materials: { Material },
	maxQuantity: number,
	maxUnitPrice: number,
	maxItemQuantity: number?,
	maxItemUnitPrice: number?,
	visibleListings: number,
	searchLimit: number,
}

export type MaterialListing = { read count: number, read unitPrice: number }
export type OwnListing = MaterialListing & { read listingId: string, read expiresAtSec: number }
export type MaterialProjection = {
	read materialId: string,
	read label: string,
	read held: number,
	read npcFloor: number,
	read npcCeiling: number,
	read loaded: boolean,
	read listings: { MaterialListing },
	read own: { OwnListing },
}
type SearchRow = MaterialListing & { read materialId: string, read label: string, read own: boolean }
type SearchProjection = { read materialId: string, read ceilingUnitPrice: number, read rows: { SearchRow } }
export type ItemRow<R> = {
	read listingId: string?,
	read bookId: string,
	read itemId: string,
	read name: string,
	read slot: string?,
	read levelReq: number?,
	read rarity: R,
	read family: string?,
	read count: number,
	read unitPrice: number,
	read own: boolean,
	read expiresAtSec: number,
}
export type ItemPage<R> = {
	read ok: boolean,
	read reason: string?,
	read rows: { ItemRow<R> },
	read total: number,
	read page: number,
}
export type ListableItem<R> = {
	read itemId: string,
	read name: string,
	read slot: string?,
	read levelReq: number?,
	read rarity: R,
	read count: number,
	read suggestedPrice: number,
}
export type Projection = {
	read available: boolean,
	read realmId: string | false,
	read feeBps: number,
	read materials: { MaterialProjection },
	read coin: number?,
	read maxQuantity: number?,
	read maxUnitPrice: number?,
	read search: SearchProjection?,
}

export type Dependencies<R> = {
	read book: BookService,
	read catalog: Catalog,
	read walletFor: (number) -> Wallet?,
	read realmFor: (number) -> string?,
	read characterFor: ((number) -> string?)?,
	read clock: () -> number,
	read newOpId: () -> string,
	read tradingAllowed: (number) -> boolean,
	read items: Items<R>?,
	read lockers: LockerService?,
}

export type Service<R> = {
	read join: (number) -> Outcome,
	read list: (number, unknown, unknown, unknown) -> Outcome,
	read buy: (number, unknown, unknown, unknown) -> Outcome,
	read cancel: (number, unknown, unknown) -> Outcome,
	read refresh: (number) -> Outcome,
	read npcSell: (number, unknown, unknown) -> Outcome,
	read npcBuy: (number, unknown, unknown) -> Outcome,
	read listItem: (number, unknown, unknown, unknown) -> Outcome,
	read buyItem: (number, unknown, unknown, unknown) -> Outcome,
	read searchItems: (number, unknown) -> ItemPage<R>,
	read listable: (number) -> { ListableItem<R> },
	read search: (number, unknown, unknown) -> Outcome,
	read projection: (number) -> Projection,
	read forget: (number) -> (),
}

export type ItemFilters = {
	read page: number?,
	read ceilingUnitPrice: number?,
	read minLevel: number?,
	read maxLevel: number?,
	read bookId: string?,
	read itemId: string?,
	read own: boolean?,
	read slot: string?,
	read rarity: string?,
	read family: string?,
	read classId: string?,
}

export type GoodsOps = {
	read bookIds: () -> { string },
	read isCategoryBook: (unknown) -> boolean,
	read bookFor: (unknown) -> (string?, string?),
}
export type Config<R> = {
	read items: Items<R>,
	read goods: GoodsOps,
	read matchesItem: (Item<R>, ItemFilters) -> boolean,
	read settlement: SettlementHost.Host,
	read search: (unknown, unknown, unknown) -> { Books.Listing }?,
	read npcTrade: (unknown, unknown, unknown, unknown, unknown) -> Wallets.Result,
	read feeBps: number,
	read joinRetrySec: number,
	read maxActiveListings: number,
	read maxCatalogUnitPrice: number,
	read maxSearchLimit: number,
	read maxSearchPrice: number,
}
export type Host<R> = { read mount: (Dependencies<R>) -> (Service<R>?, string?), read MAX_ACTIVE_LISTINGS: number }

return table.freeze({})
