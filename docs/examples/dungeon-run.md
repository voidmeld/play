# Instanced dungeon run example

A party enters a private dungeon, fights through its rooms, wipes, recovers, loses its leader and still finishes with rewards paid exactly once.
This example walks that whole run with the Play families that carry it, over plain tables, with no engine and no content of its own.
Run it with `lute run examples/dungeon-run/run.luau`; the source is [examples/dungeon-run/run.luau](../../examples/dungeon-run/run.luau), and the run package, room content and party-run ports sit beside it in [instance.luau](../../examples/dungeon-run/instance.luau).

## What it shows

| Step | Family | What the game gets |
| --- | --- | --- |
| Form a party of three | [`social` membership](../api/social.md#social) | One state with a leader, invites that clear on acceptance and a roster the run reads |
| Ask an NPC for entry | [`dialogue`](../api/social.md#dialogue) | A bounded choice request, a session that closes out of reach, an offer on a choice and a choice sent once |
| Admit the party to a private run | [`roblox-party-run`](../api/roblox-party.md#roblox-party-run) | `group_too_small` in the preview, `leader_required` for a member, one run for the leader and `run_already_active` after |
| Derive each member from level and gear | [`stats`](../api/abilities.md#stats) | Base, gear and effective values, maximum health, mitigation and a named attack value |
| Clear rooms by wave, checkpoint and boss | [`quest` run](../api/quests.md#quest) | A tracker that spawns the next wave, detects the checkpoint, calls adds at half health and reports the room cleared |
| Queue the next cast | [`cast`](../api/abilities.md#cast) | A press outside the window is dropped, one inside it fires when the cooldown ends and a second requeue is refused |
| Resolve strikes and blocks by key | [`combat` hits](../api/combat.md#combat) | The same key always gives the same miss, crit, hit or block, with the roll the game injects |
| Let threat pick the target | [`threat`](../api/actors.md#threat) | A ranged takeover past the threshold, a taunt back and removal of a fallen or departed actor |
| Burn and stun the boss | [`effects`](../api/abilities.md#effects), [`control`](../api/abilities.md#control) | Stacks, a tick, an extension and expiry; a capped full stun, a halved one, then immunity until the window resets |
| Die, be revived, then wipe | [`death`](../api/actors.md#death) | Debt taken and restored, a revive window with each refusal, a hold before release and a release point |
| Wipe, rejoin and change leader | [`roblox-party-run`](../api/roblox-party.md#roblox-party-run) | A second attempt at the checkpoint, a seat kept for a reconnect inside the window and the next member as leader |
| Complete and settle | [`roblox-party-run`](../api/roblox-party.md#roblox-party-run) | The last phase waits for the settlement record, completes once and refuses a replayed outcome |
| Share XP and roll loot | [`social` sharing](../api/social.md#social), [`loot`](../api/items.md#loot) | XP split among members near the kill, replayable drops with receipts and a need-before-greed decision per drop |
| Retire the run | [`roblox-party-run`](../api/roblox-party.md#roblox-party-run) | The run stays while a payout is owed, retires once after it and reports later retires as replays |

## The party and the keeper

[`membership`](../api/social.md#social) opens the party, and each invite and acceptance returns the next state.
The leader's conversation goes through [`conversation.rules`](../api/social.md#dialogue) and [`session.new`](../api/social.md#dialogue): the game attaches an `enter` offer to the first choice, a member standing too far away gets `out_of_range` and the session closes, and [`choice.once`](../api/social.md#dialogue) sends a pressed choice a single time.

## Admission

[`ledger` and `journey`](../api/roblox-party.md#roblox-party-run) sit over the [run core](../api/quests.md#quest) with the ports in [instance.luau](../../examples/dungeon-run/instance.luau).
`journey.readiness` previews the admission while the party is one short, `journey.start` refuses a member who is not the leader and publishes that refusal to them, and the leader's start opens one run for all three.

## The fight

[`sheet.rules`](../api/abilities.md#stats) turns a level and worn items into health, mitigation and an attack value; an item in the wrong slot adds nothing.
[`run.encounters`](../api/quests.md#quest) owns the room: it spawns each wave when the last one falls, reports the checkpoint when a member stands on it and calls the boss's adds at half health.
Every strike goes through [`hits.strike`](../api/combat.md#combat) under a key built from the run, the enemy, the strike number and the attacker, so a replay resolves the same way. The roll is the library's `hits.exactRoll`.
The damage feeds [`threat`](../api/actors.md#threat), a cast pressed during the cooldown waits in the [`cast` queue](../api/abilities.md#cast), the burn is a [`timed` effect](../api/abilities.md#effects) and repeated stuns shrink under [`diminishing`](../api/abilities.md#control).

## Death, wipe and recovery

One member falls: [`debt`](../api/actors.md#death) takes a slice of XP, [`revive`](../api/actors.md#death) refuses a self-revive, a reviver out of reach and a closed window, then allows the ally who walked over, and [`release.choose`](../api/actors.md#death) restores the debt.
When everyone falls, `release.canRecover` holds the party for the delay and `journey.wipe` returns them to the exit with the checkpoint kept and the attempt raised.
A member then disconnects and reconnects inside the recovery window, and when the leader departs the run passes leadership to the next connected member.

## Completion, rewards and retirement

`journey.observeWorldOutcome` holds the boss phase with `settlement_pending` until the game's settlement record is written, then completes the run once.
The payout shares XP through [`roster.sharing`](../api/social.md#social), which leaves out the member who left the instance, rolls two drops with [`loot` roll](../api/items.md#loot) and settles each with a [`loot` decision](../api/items.md#loot).
A second payout does nothing, a replayed outcome returns `run_not_active`, and `journey.retireSettled` retires the run only after the payout.

## What the game supplies

The game owns the run package and room content, enemy health and behaviour, the admission rule, items and stat formulas, hit chances and the roll, threat thresholds, effect and stun durations, death and revive timings, loot tables and XP amounts.
It also stores the party, the settlement record and the receipts, moves characters between places and draws everything the player sees.

## Not shown

Seat replacement and restore after a server move are covered by the [party-run fixture](../../src/roblox/party-run.verify.luau).
The example stores settlement and loot receipts in plain tables; a game writes them through its own durable store.
