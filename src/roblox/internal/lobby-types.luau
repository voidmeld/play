--!strict

local Admission = require("./admission-types")
local RosterKernel = require("../../core/identity/roster")
local Routing = require("../../core/identity/routing")

type Context = Admission.Context
type Card = RosterKernel.CharacterIdentity
type Roster = RosterKernel.Roster
export type Disconnectable = { Disconnect: (Disconnectable) -> () }
export type Subscription = (() -> ()) | Disconnectable
export type Lease = {
	read characterId: string,
	read sessionId: string,
	read acquisitionId: string,
	read revision: number,
}
export type Selected = { read characterId: string, read realmId: string, read level: number }
export type Choice = {
	read realmId: string,
	read peopleId: string,
	read classId: string,
	read appearancePresetId: string,
}
export type Carrier = {
	read userId: number,
	read characterId: string,
	read routeId: string,
	read fence: number,
	read destinationPlaceId: number,
	read expiresAtUnix: number,
}
export type Receipt = { read userId: number, read characterId: string, read profileVersion: number }
export type Boundary = {
	read stage: string,
	read source: string,
	read outcome: string,
	read requestId: string,
	read actor: string,
}
export type Loaded<A> = { read ok: boolean, read value: A?, read reason: string? }
export type Released = { read ok: boolean }
export type Invalid = { read reason: string, read field: string? }
export type Admitted = {
	read ok: boolean,
	read reason: string?,
	read lease: Lease?,
	read context: Context?,
	read releaseReason: string?,
	read profileInvalid: Invalid?,
}
export type AdmissionRequest<A> = {
	read userId: number,
	read characterId: string,
	read sessionId: string,
	read acquisitionId: string,
	read account: A,
}
export type ProjectionRequest = { read requestId: string }
export type SelectionRequest = { read requestId: string, read characterId: string, read accountRevision: number }
export type DepartureRequest = { read requestId: string, read destinationId: string }
export type CreationRequest = Choice & { read requestId: string, read displayName: string }
export type DeletionRequest = { read requestId: string, read kind: string, read characterId: string? }
export type Handler<P> = (boolean, P, unknown) -> ()
export type Channels = {
	read projection: (unknown) -> unknown,
	read selection: (unknown) -> boolean,
	read departure: (unknown) -> boolean,
	read present: () -> boolean,
}
export type Players<P> = {
	read userId: (P) -> number?,
	read present: (P) -> boolean,
	read getPlayers: () -> { P },
	read connectAdded: ((P) -> ()) -> Subscription,
	read connectRemoving: ((P) -> ()) -> Subscription,
	read mark: (P, string) -> (),
}
export type Accounts<A> = {
	read load: (number) -> Loaded<A>,
	read validate: (unknown) -> Roster,
	read acknowledgeRetirement: ((A) -> (A?, string?))?,
	read releaseLease: (number, string, string, string, number) -> Released,
	read accountLimit: number,
	read realmLimit: number,
}
export type Selection<A> = {
	read initial: () -> unknown,
	read load: (unknown, A, number) -> unknown,
	read select: (unknown, A, number, unknown) -> unknown,
	read revalidate: (unknown, A, number, unknown) -> Selected?,
}
export type Admission<A> = {
	read admit: (AdmissionRequest<A>, ((string) -> ())?) -> Admitted,
	read leaseHeldSeconds: (string) -> number?,
}
export type Profiles = {
	read load: (Context) -> unknown,
	read current: (Context) -> unknown,
	read unload: (Context) -> boolean,
	read project: (unknown, number, string) -> unknown,
	read lockedByAnotherSession: (unknown) -> boolean,
}
export type Sessions<P> = {
	read bind: (P, Context) -> (boolean, string?),
	read release: (P, Context?) -> boolean,
	read current: (P) -> Context?,
}
export type Wire = {
	read decodeProjection: (unknown) -> ProjectionRequest?,
	read projected: (string, unknown, number, unknown) -> unknown,
	read projectionRefused: (string, string) -> unknown,
	read decodeSelection: (unknown) -> SelectionRequest?,
	read selectionAccepted: (string, string, number, number, unknown) -> unknown,
	read selectionRefused: (string, string, number?) -> unknown,
	read decodeDeparture: (unknown) -> DepartureRequest?,
	read departureAccepted: (string, string) -> unknown,
	read departureRefused: (string, string) -> unknown,
}
export type Creation<P> = {
	read decode: (unknown) -> CreationRequest?,
	read choose: (CreationRequest) -> (Choice?, string?),
	read submit: (number, unknown) -> unknown,
	read accepted: (string, string, unknown, number) -> unknown,
	read refused: (string, string) -> unknown,
	read paused: (() -> boolean)?,
	read created: ((P, Choice) -> ())?,
}
export type Deletion = {
	read decode: (unknown) -> DeletionRequest?,
	read recent: (number) -> { unknown }?,
	read delete: (number, string) -> unknown,
	read restore: (number, string) -> unknown,
	read published: (string, unknown, { unknown }, number) -> unknown,
	read refused: (string, string) -> unknown,
}
export type Destinations = {
	read choose: (Selected, Card?, unknown, string) -> string?,
	read resolve: (Selected, Card?, string) -> unknown,
}
export type Party = { read partyId: string, read members: { number } }
export type Reservation = {
	read applies: (string) -> boolean,
	read party: ((number) -> Party?)?,
	read reserve: (unknown) -> unknown,
	read cancel: (Carrier) -> unknown,
	read matchmakingType: string?,
}
export type Teleport<P, O> = {
	read createOptions: () -> (O, (() -> ())?),
	read carry: (O, Carrier, string?) -> (),
	read carried: (O) -> unknown,
	read teleport: (number, P, O) -> unknown,
	read connectFailed: ((P, number, O) -> ()) -> Subscription,
}
export type Serve<P> = {
	read projection: ((boolean, P, unknown) -> unknown) -> () -> (),
	read selection: (Handler<P>) -> Subscription,
	read departure: (Handler<P>) -> Subscription,
	read creation: ((Handler<P>) -> Subscription)?,
	read deletion: (Handler<P>) -> Subscription,
}
export type Send<P> = {
	read selection: (P, unknown) -> (),
	read departure: (P, unknown) -> (),
	read creation: ((P, unknown) -> ())?,
	read deletion: (P, unknown) -> (),
}
export type Hooks<P> = {
	read visitStarted: ((P) -> ())?,
	read visitEnded: ((P) -> ())?,
	read direct: ((P, Channels) -> ())?,
	read boundary: ((P, Boundary) -> ())?,
	read refusal: ((number, string, string?) -> ())?,
	read departed: ((boolean) -> ())?,
	read timing: ((string, number) -> (string) -> ())?,
	read log: ((string) -> ())?,
}
export type Ports<P, A, O> = {
	read players: Players<P>,
	read accounts: Accounts<A>,
	read selection: Selection<A>,
	read admission: Admission<A>,
	read profiles: Profiles,
	read sessions: Sessions<P>,
	read receipt: (P, Receipt?) -> boolean,
	read profileVersion: number,
	read wire: Wire,
	read creation: Creation<P>?,
	read deletion: Deletion,
	read destinations: Destinations,
	read routing: Routing.API,
	read policy: Routing.Policy,
	read handoff: (unknown) -> Carrier?,
	read reservation: Reservation?,
	read travelPaused: (() -> boolean)?,
	read teleport: Teleport<P, O>,
	read serve: Serve<P>,
	read send: Send<P>,
	read hooks: Hooks<P>?,
	read sessionId: string,
	read operationId: (number, number) -> string,
	read clock: () -> number,
	read registerClose: (() -> ()) -> () -> boolean,
	read dispose: () -> boolean,
	read report: (string) -> unknown,
}
export type EntryStatus = {
	read userId: number,
	read cancelled: boolean?,
	read departureState: string?,
	read admitted: boolean?,
	read token: string?,
	read creating: boolean?,
}
export type Snapshot = {
	read userId: number?,
	read present: boolean?,
	read allowed: boolean?,
	read entry: EntryStatus?,
}

return table.freeze({})
