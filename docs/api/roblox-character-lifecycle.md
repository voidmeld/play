# Character creation and deletion

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-character-creation

Create characters through one resumable, fenced transaction with a durable account, a global name registry and an
account lease. Import [roblox/character-creation](../../src/roblox/character-creation.luau) and call `create(config)` with
the identity policy, the configured account aggregate (`identity.account.create(policy, extension)`) and a catalog of
the choices you offer. The family is generic over the account extension and the selection you present, so adopter fields
on the account survive every creation write and your client receives your own selection shape.

[roblox-character-creation.luau](../../examples/snippets/roblox-character-creation.luau) begins with its requires:
```luau
local Accounts = require("../../tools/fixtures/character-accounts")
local Creation = require("@play/src/roblox/character-creation")
local Result = require("@play/src/kernel/result")
```

Create the family from your policy, account aggregate and catalog, bind its repository to your stores and submit a creation through the authority, as in [roblox-character-creation.luau](../../examples/snippets/roblox-character-creation.luau):
```luau
local family = Creation.create({ policy = Accounts.policy, account = Accounts.accounts, catalog = Accounts.catalog })
local repository = assert(family.repository({
	accounts = stores,
	names = stores,
	leases = stores,
	accountKeyFor = world.accountKey,
	nameKeyFor = world.nameKey,
	leaseKeyFor = world.leaseKey,
}))
local authority =
	assert(family.authority({ repository = repository, now = now, identity = identity, approveName = approve }))
local created = authority.submit(101, request(" Example One "))
assert(created.ok and created.selection.name == "Example One" and created.selection.characterId == "character.1")
local taken = authority.submit(102, request("example one"))
assert(not taken.ok and taken.error == "name_taken")
```

**State shape.** The account owns the roster, the committed profiles and receipts and the single live creation
transaction. The name registry holds one claim per canonical name across every account. The account lease holds one
session and a fence per account; every creation phase is written under the fence that prepared or took over the
transaction.

**Operations and host requirements.** `repository({ accounts, names, leases, accountKeyFor, nameKeyFor, leaseKeyFor })`
binds the three records to stores with `updateOutcome` and an optional uncached `getUncachedOutcome` read, such as
`persistence.store-host` stores. The key functions own store keys and scoping; a nil or throwing key refuses as
`identity_invalid`. It returns:

- `loadAccount(userId)` creates an empty account on first read, applies `revive` to a stored row before validation and
  writes `upgrade` once when it returns a newer account.
- `compareAndSwapAccount(expected, desired)` writes exactly one revision, answers an exact replay as committed and
  refuses a stale writer as `account_conflict`. `preserve(existing, desired)` keeps fields that other writers own, such
  as quotas, out of the swap.
- `amendAccount(userId, amend)` runs a guarded update for extension writes and returns the amendment's own refusal.
- `claimName` and `releaseName` claim, replay, release and reclaim one canonical name. A claim left by the same
  account's prepared creation is replaced, so a crash between the claim and its account write cannot strand a name.
- `acquireAccountLease`, `renewAccountLease` and `releaseAccountLease` fence, renew, expire, take over and release the
  account lease, refusing as `lease_held`, `lease_not_owned`, `lease_expired`, `lease_absent` or `lease_stale`.

`authority({ repository, now, identity, approveName })` returns `submit` and `lookup`. `now` stamps the account lease
that other servers compare, so it must be wall time comparable across servers and restarts; see
[shared time](../api.md#shared-time). `submit(userId, request)` takes `{ name, realmId, peopleId, classId, appearancePresetId }`,
normalizes the name with `catalog.name` or the policy, and checks `catalog.offered` and `approveName` before any write.
It then takes the account lease, prepares the transaction, claims the name, prepares the profile, commits the roster
entry, releases the lease and clears the terminal state. Before the roster commit any refusal rolls back the name and
the lease; after it the creation only moves forward. A later `submit` of the same request resumes a stranded creation
under its stored operation, persisting a takeover of an expired lease fence first, and a committed request replays its
receipt without a new identity. `lookup` answers a committed receipt or `receipt_absent`. `catalog.present` builds the
selection; a creation it cannot present refuses as `invalid_authorship`. Refusals name their cause
(`invalid_authorship`, `receipt_conflict`, `name_taken`, `creation_aborted`, lease and storage reasons); a throwing
collaborator becomes `authority_callback_failed`. `identity.account-lease` `held` and `cleared` check the lease
readbacks for this host and for [character deletion](#roblox-character-deletion), and its `authority` accepts this
repository unchanged. Keep store names, keys, content catalogs, name moderation and remotes in the game.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/character-creation.verify.luau`

Its accounts come from the [account fixture](../../tools/fixtures/character-accounts.luau).

**Invariants**
- Every creation write is fenced by the account lease that prepared or took over the transaction.
- A creation is compensated only before its roster entry is durable; afterwards it only completes.
- Every resume reuses the stored operation identity; a name, profile or roster entry is never applied twice.
- A committed request replays its receipt and never allocates a second character.

## roblox-character-deletion

Delete a committed character with a durable, restorable tombstone and a bounded recently deleted list. Import
[roblox/character-deletion](../../src/roblox/character-deletion.luau) and call `create(config)` with the identity policy,
the configured account aggregate (`identity.account.create(policy, extension)`), the character lease record and store
kernels and the retirement planner. The family is generic over the account extension, so adopter fields on the account
survive deletion and restore unchanged.

[roblox-character-deletion.luau](../../examples/snippets/roblox-character-deletion.luau) begins with its requires:
```luau
local Accounts = require("../../tools/fixtures/character-accounts")
local Deletion = require("@play/src/roblox/character-deletion")
local Result = require("@play/src/kernel/result")
local Retirement = require("@play/src/core/identity/retirement")
```

Create the family from your policy, account aggregate, lease kernels and retirement planner, then delete a character through the authority and list it as restorable, as in [roblox-character-deletion.luau](../../examples/snippets/roblox-character-deletion.luau):
```luau
local family = Deletion.create({
	policy = Accounts.policy,
	account = Accounts.accounts,
	lease = Accounts.leaseRecord,
	leases = Accounts.leases,
	retirement = retirement,
})
local ledger = assert(family.persistence(records))
local authority =
	assert(family.authority({ repository = repository, persistence = ledger, now = clock, identity = mint }))
local deleted = authority.submit(101, { characterId = "character.a" })
assert(deleted.ok and deleted.deletion.name == "Example One")
local recent = authority.recentlyDeleted(101)
assert(recent.ok and #recent.entries == 1 and recent.entries[1].characterId == "character.a")
```

**State shape.** The account owns the roster, profiles, receipts and the single live deletion transaction. Each user has
one tombstone ledger: an ordered, deduplicated array of at most `ledgerLimit` (default 24) tombstones, each the exact
roster card, creation profile and receipt of one owned character plus the deletion operation, fingerprint and fence. A
deleted character's lease record carries a retirement, so no session can lease it until it is restored.

**Operations and host requirements.** `persistence({ store, leaseKeyFor, tombstoneKeyFor, clock })` binds the ledger and
lease records to one atomic `Store`. Its `clock` stamps stored leases and tombstones, so it must be wall time comparable
across servers and restarts; see [shared time](../api.md#shared-time). `retireCharacter` and `restoreCharacter` stamp or lift the
lease retirement. `entombCharacter` records a tombstone, answering an exact replay without writing. `tombstoneFor`,
`recentlyDeleted` and `exhumeCharacter` purge expired rows before they answer. `reconcile(account, characterId)` repairs
the lease record from the account alone: it retires a row whose deletion is live and restores a row whose retirement no
roster or deletion explains.

`authority({ repository, persistence, now, identity })` returns `submit`, `restore` and `recentlyDeleted`. The
repository supplies `loadAccount`, `compareAndSwapAccount`, `claimName`, `releaseName`, `acquireAccountLease` and
`releaseAccountLease` with committed readbacks. `submit(userId, { characterId })` takes the account lease, prepares the
deletion, writes the tombstone and the lease retirement before it removes the roster entry, then releases the name and
the lease. A later `submit` resumes a stranded deletion from its stored phase under the same operation, taking over an
expired lease fence first. Before the roster removal is durable, any refusal rolls back; after it, the deletion only
moves forward. `restore` reclaims the name, lifts the retirement, appends the tombstoned card, profile and receipt to
the roster and drops the tombstone, inside `retentionSeconds` (default 90 days). It checks that the roster has room
before it claims the name. After any later refusal, and when a collaborator throws, it reads the account again under the
account lease and calls `releaseName` unless the character is on the roster. A roster write whose outcome is unknown is
fenced by one more account revision first, so it cannot land afterwards. If storage refuses that cleanup, this authority
keeps it in memory and tries again on the user's next `submit`, `restore` or `recentlyDeleted`. Until it succeeds,
`restore` answers `name_release_pending`. If the server stops first, the name stays with the deleted character until the
same user restores it, so keep one authority for the server's lifetime.

`sealed(operationId)` marks deletions that the operator performed rather than the player: they stay in the ledger for
recovery tooling but are hidden from `recentlyDeleted` and refuse `restore` as `tombstone_sealed`. Refusals name their
cause (`character_absent`, `creation_in_progress`, `deletion_in_progress`, `tombstone_absent`, `tombstone_expired`,
`name_taken`, storage reasons); a throwing collaborator becomes `authority_callback_failed`. Keep store names, keys,
account extension, naming rules and remotes in the game.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/character-deletion.verify.luau`

**Invariants**
- The tombstone and the lease retirement are durable before the roster entry disappears.
- A deletion is compensated only before its roster removal is durable; afterwards it only completes.
- Every resume reuses the stored operation identity; no consequence is applied twice.
- A restore returns the exact stored card, profile and receipt, or leaves the account's characters unchanged.
- A refused restore never releases the name of a character that is on the roster.
