# An upgradeable layout for the store realm

`r/gnoland/store/v0` is one immutable realm, so every rule fix is a new path where apps list again and stars start over ([ADR-004 L188-L193](https://github.com/gnolang/gno/blob/f210fc052b98f633d18ca9791eac01c50baf7e80/gno.land/adr/adr-004-gnoweb-store.md#L188-L193)). The four realm bugs found in review so far (confusable-title folding, a claim's slug never returned, unhide refused on a taken title, a hidden listing's `Register` still emitting `StoreRegistered`) are all rule bugs, and each would cost that migration.

This proposes two realms instead of one: a small permanent realm that keeps the records, the entry points and the events, and a rules realm that GovDAO replaces by proposal. A prototype of it runs under the VM and on a node; every behaviour claimed below names the test that shows it, and what was not run is marked **not prototyped** or **not measured**.

File references to v0 are relative to `examples/gno.land/r/gnoland/store/v0/` at `f210fc052`. Prototype references are relative to `examples/gno.land/r/gnoland/storeproto/`.

## What this does not achieve

- **A bug in the permanent realm still needs a new path.** It is 340 lines (`store.gno` 233, `tx.gno` 107) against 2,954 production lines in v0, and it holds no store rule, but it is not zero.
- **`Register`'s parameter list is frozen**, because apps call it from immutable code. A new listing field cannot become a new `Register` argument: it arrives through another call.
- **A rules realm can never do what the permanent realm gave it no method for.** The prototype gives it key-value reads, writes, a forward range and events. It cannot call another realm as the store or move coins.
- **A panic in the rules aborts the caller's transaction**, an app's deploy included, and the permanent realm cannot catch it.
- **It costs gas**: +49% on a star and +70% on a deploy that registers, against the same rules in one realm, on a node.

## Layout

| Realm | Holds | Who writes | Changes by |
|---|---|---|---|
| `r/gnoland/store` (permanent) | every record, as `key -> string` in one tree; the candidate and the live rules; the crossing entry points; `Render`, `Block`, `Badge`, `View`; the GovDAO proposal builders | only its own code, on behalf of the live rules, during one call | never |
| `r/gnoland/store/logic/v<N>` (rules) | no state. Validation, title folding, quotas, constants, taxonomy, record layout, indexes, markdown | n/a | a new realm at `v<N+1>`, made live by a GovDAO proposal |
| `p/gnoland/store/record` | the packed-record codec | n/a | never (a new codec is a new package) |
| `p/gnoland/store/view/v<N>` | the types `View` returns for the rules of the same version | n/a | a new package, deployed with the rules realm that needs it |

The permanent realm declares two types and nothing else of the store's domain (`store.gno:19`, `tx.gno:8`):

```go
type Logic interface {
	Exec(tx *Tx, verb string, args []string) string // a write
	Query(tx *Tx, path string) string                // a markdown read: a Render path, "block/...", "badge/..."
	View(tx *Tx, path string) any                    // a structured read, in a type the rules declare
}
```

`Tx` is what the rules get for one call: the caller's address, its realm path, whether it is a direct user call, whether GovDAO is executing, and `Get`, `Set`, `Remove`, `Range`, `Emit` over the records. The permanent realm builds it from `cur.Previous()` in the crossing entry point, hands it to the live rules, and closes it when they return (`store.gno:61-81`).

A call goes: app or user, cross-call into `store.Register` / `Star` / `Call(verb, payload)`, then a plain method call into the rules. There is one realm crossing, the same as v0. The rules never see a `realm` value.

### How an upgrade works

1. Anyone deploys the new rules realm. Its `init` calls `store.Offer`, which files it as a candidate under the path the VM reports for it (`store.gno:154-172`). Nothing else changes.
2. `store.ProposeLogic(path)` builds a GovDAO proposal naming that path (`store.gno:176-184`). Once voted and executed, the candidate is live.
3. A rollback is the same proposal, naming an earlier path.

On a node: the rules deploy cost 23,442,871 gas and 17,915 bytes, and their view package 3,554,142 gas and 1,169 bytes; proposing 24,257,686 gas, the vote 18,332,739, the execution 21,287,969. The execution's storage delta was -8 bytes: no record moves (`storeproto_upgrade.txtar`).

### Authority

| Actor | May |
|---|---|
| anyone | deploy a rules realm, which offers itself and stays inert |
| GovDAO | make an offered rules realm live; run a GovDAO-only verb (`ProposeCall`) |
| the live rules | read and write every record, during a call the permanent realm routed to them |
| a retired or never-voted rules realm | nothing |
| a deployer key | nothing, with one exception below |

The exception is the first rules realm: a path constant in the permanent realm goes live by offering itself while no rules are live (`store.gno:30`, `:169`), so a chain without a GovDAO vote has a working store. That path must be deployed with the permanent realm. After that the constant is dead code.

A one-way `ProposeFreeze`, after which no rules realm can be made live, would end upgradeability for those who want code they can audit once. **Not prototyped.**

### What the VM guarantees here

| Claim | Shown by |
|---|---|
| The rules see the app that called `Register`, two frames away, not the store | `TestRegisterFromAppInit`, `TestLogicSeesTheCallerNotTheStore` |
| A `maketx run` script and a realm cannot star for a user | `TestStarNeedsADirectUserCall`; txtar `star_by_script.gno` |
| A realm calling `Register` lists itself, never another path | `TestRegisterListsTheCallerOnly` |
| A realm cannot build a `Tx`: `&store.Tx{}` fails with `cannot allocate gno.land/r/gnoland/storeproto.Tx in realm ...`, and a zero `Tx` is closed | `forge_tx_filetest.gno`, `TestUnvotedRealmCannotWrite` |
| An offered, unvoted realm writes nothing | `TestUnvotedRealmCannotWrite`; txtar `evil` |
| A rules realm that stores the `Tx` of a call keeps a pointer the store refuses once the call is over | `TestRetiredLogicKeepsNoAccess`; txtar `Replay` |
| `Render` and `View` cannot write | `TestReadsCannotWrite` |
| Swapping rules moves no record; listings and stars are read by the new rules | `TestSwapLogicKeepsRecords`; txtar |
| Rollback works, and the old rules keep a field they do not know | `TestRollback`; txtar |
| An event emitted through `Tx.Emit` carries the store's path; one the rules emit themselves carries theirs | `events_filetest.gno`; txtar `ProbeDirect` / `ProbeViaTx` |
| A rules panic aborts the caller, and a `recover` in the realm that called the rules does not catch it | `TestLogicPanicAbortsRegister`, `TestRecoverDoesNotCatchAnotherRealmsPanic`; txtar `applate` |

## Where each piece of v0 goes

| v0 | Goes to | Notes |
|---|---|---|
| Listings (`listing.gno:16-49`), stars (`listing.gno:53-64`), voters (`store.gno:56-62`) | permanent realm, one packed string per record, keyed by prefix (`l/`, `s/<listing>/<addr>`, `v/<addr>`) | the permanent realm does not know the layout |
| Validation (`validate.gno:36`), title folding (`listing.gno:711-875`), `upsert` (`listing.gno:163`), namespace ownership (`store.gno:159-168`) | rules realm | the rules import `r/sys/users` and `r/sys/names` themselves. **Not prototyped** |
| Constants and quotas (`store.gno:23-49`), taxonomy (`taxonomy.gno:16-28`), core namespaces (`front.gno:87`), hide reasons (`admin.gno:43`) | rules realm constants | a change is a new rules realm. Making the taxonomy a record that a GovDAO verb edits is an option |
| Shelf and rank indexes (`listing.gno:132-157`), builders, pulse (`pulse.gno:8`) | derived records in the same tree, under their own prefixes, kept by the rules on each write | v0 indexes hold `*listing`; here they hold a key, so a shelf row costs a second read |
| JSON API (`render.gno:24-28`, `api.gno:18`) | `View(path)` on the permanent path, answered by the rules with a struct from their view package. Clients read it with `vm/qeval_json`, which encodes it in Go, outside the VM; no realm builds JSON | The result's type follows the live rules (`view/v1.Listing`, then `view/v2.Listing` after the swap), so a new field needs no new entry point (`TestSwapLogicKeepsRecords`; txtar). `vm/qeval_json` sends fields by position, so the record rule holds here too: a new field goes last |
| Markdown store (`render.gno:41`) | rules, through `Render` | |
| `Block`, `Badge` (`render.gno:150`, `:180`) | permanent realm, same signatures, answered by the rules | an embedding realm imports the permanent path once: `TestRegisterFromAppInit` reads both through a fake app's `Render` |
| Typed reads (`reads.gno:11-99`) | `Read(key)` and `Scan(start, end, limit)` return raw records from the permanent realm; a rules realm or a `/p/` codec decodes them | a realm that wants a typed `Listing` imports a codec version. The permanent realm exports no listing struct, because it could never gain a field |
| GovDAO proposals (`admin.gno:59-131`, built at `:227`) | `ProposeCall(verb, payload)` in the permanent realm; the rules check `tx.IsGov()` | `TestGovOnlyVerb`. The proposal fails if other rules are live by execution. v0's per-proposal titles and creation-time checks (`admin.gno:75-82`) need the rules to supply the title: **not prototyped** |
| `ProposeSuccessor` (`admin.gno:118`), `successor` (`admin.gno:37`) | replaced by `ProposeLogic` | `Read` / `Scan` remain the way out if the permanent realm itself must be replaced, as `reads.gno:3-6` is today |
| Events (`store.gno:102`, `:105`, `:149`, `:201`, `:235`, `:246`) | emitted by the rules through `Tx.Emit` | `chain.Emit` stamps the package of the code that calls it (`gnovm/stdlibs/chain/emit_event.go:108-110`), so only an emit inside the permanent realm keeps one `pkg_path` across upgrades |
| Seed (`seed.gno:10`) | the first rules realm's `init`, through a verb that accepts only its own path | **not prototyped** |

## What is frozen for good

1. The path, and the signatures of `Register`, `Star`, `Call`, `Render`, `Block`, `Badge`, `View`, `Read`, `Scan`, `Offer`, `ProposeLogic`, `ProposeCall`.
2. The `Logic` interface (three methods) and `Tx`'s method set (nine methods).
3. The storage engine: one `avl.Tree` of `string -> string`.
4. What a `Tx` says about the caller: address, realm path, direct user call, GovDAO. Every `realm` predicate derives from the address and the path.
5. The import of `r/gov/dao` and its path as the one authority.

It stays small by holding no store rule: no validation, no constant, no category, no record layout, no index, no event name, no markdown. New operations need no new function, because `Call(verb, payload)` reaches any verb the live rules define (`TestNewVerbWithoutANewEntryPoint`: v2 adds `unstar`).

The typed entry points exist only where a caller's code is itself immutable (`Register`, from an app's `init`) or where gnoweb builds a link (`Star`). Which of v0's stay typed is an open question.

## Schema evolution

A record is a list of length-prefixed string fields (`p/gnoland/storeproto/record`). Three rules make a new field free:

- fields are only appended;
- a read of a missing field gives `""`;
- a write keeps the fields it does not know.

`TestNewFieldWithoutMigration`: v1 writes `path, title, stars`. v2 adds `tagline`. A record v2 has not touched keeps its three fields and renders with no tagline; a record v2 writes gains the fourth. `TestRollback`: v1, live again, updates a four-field record and the tagline survives.

A field that changes meaning, or a record that splits, is a new key prefix filled lazily or by a paged verb. **Not prototyped.**

The costs: a field has no type, a corrupt record panics every call that reads it, and every touch parses and re-packs the string.

## Derived indexes after a rule change

v2 makes titles unique whatever their case. v1's index (`t/<title>`) cannot answer that, so v2 keeps its own (`t2/<folded title>`):

- until it is built, v2 refuses listings with the reason `reindexing`, and keeps serving reads and stars;
- anyone builds it with `Call("reindex", n)`, `n` listings per call, a cursor kept in the records;
- of two existing listings that collide under the new rule, the first in key order holds the title and the other is reported by an event.

`TestReindexAfterARuleChange` and the txtar run it. Its limits:

- An app deployed during the window is refused and must call its `Relist` again, as after a pause today (`store.gno:76-81`).
- **Rollback does not restore an index.** While v2 is live nothing maintains `t/`, so v1 after a rollback misses the titles registered under v2. Either a rules realm keeps writing its predecessor's indexes for a grace period, or the rollback target reindexes too. **Not prototyped.**
- Gas per listing indexed: **not measured** (one call over one listing: 11,288,680 gas on a node).
- Letting a candidate build its index before it goes live would remove the window. It needs the permanent realm to give candidates a write scope of their own. **Not prototyped.**

## Costs

Gas on a node, from `storeproto_upgrade.txtar`. "One realm" is `mono`: the first rules, line for line, with the records in the same realm.

| Transaction | Store + rules | One realm | Difference | store/v0 |
|---|--:|--:|--:|--:|
| App deploy whose `init` calls `Register` | 15,728,072 | 9,265,810 | +6,462,262 (+70%) | 47,708,031 |
| `Star` | 10,755,002 | 7,226,842 | +3,528,160 (+49%) | 13,109,073 |
| A call that reaches the rules and touches no record | 2,500,539 | 1,327,340 | +1,173,199 | |
| One more `Tx.Get` | +41,137 | | | |
| One more `Tx.Set` on the same key | +109,872 | | | |

The v0 column is for scale only: v0 does far more per call (ranked stars, shelves, builders, pulse), and the prototype's rules do not.

VM gas alone (`gas/filetests`, net of an empty `main`): `Register` +292,427 (+27%), `Star` +91,319 (+2.8%), `Render("")` +46,013 (+11%). The node figures are larger because a node charges 59,000 gas flat for each stored object it reads (`tm2/pkg/store/types/gas.go:410`), and I think a call through two realms reads more of them. Where the 3.5M on a star goes beyond the 1.17M of the empty call is **not attributed**.

A read of one listing through `View` costs 294,694 VM gas (`view_facade_filetest.gno`, net of the register file). The same listing built as JSON in the rules, with `strconv.Quote` and concatenation, cost 1,200,179: four times as much, before the node adds anything. That variant is not in the tree.

What the numbers say about the design:

- **Read types live outside the rules realm.** A realm reads every type it declares from storage on each transaction that loads it, whether the transaction uses the type or not. Declared in `logic/v1`, `Listing` cost every call into the store 66,748 gas more: one 59,000 read plus its bytes. In `view/v1`, named only in `View`'s body, only a read loads it. That variant is not in the tree.
- **Bytes in the permanent realm's package cost every importer's deploy.** An app deploy reads every file of the packages it imports, this README included, at about 20 gas per byte: 2,000 bytes of comment in `store.gno` added 40,020 gas to the deploy and none to a star.
- **Writes are buffered for a reason.** `Tx.Set` and `Tx.Remove` are applied when the rules return (`tx.gno:70-90`), and the rules read them back meanwhile (`TestLogicReadsItsOwnWrites`). With each write applied on the spot, the same scenario cost 378,485 gas per `Tx.Set` instead of 109,872, 11,279,163 for the star and 15,938,875 for the deploy: a write applied from inside the rules' method saves the tree at once. That variant is not in the tree.
- **How v0's real rules scale is not measured.** v0 writes several indexes per star. If the difference is mostly per call, the overhead shrinks in proportion; if it is mostly per write, it does not.

Storage: 9,592 against 9,563 bytes for the deploy, 2,091 against 2,087 for the star. The split costs no storage. Each superseded rules realm stays deployed, with its deposit, for good.

Complexity: two live realms and a codec instead of one realm; one more concept (`Tx`); records that only the rules can read.

## Risks

1. **The live rules own every record.** A voted rules realm with a bug can corrupt or erase all of it, and a rollback restores code, not data. Nothing here versions the records. The same bug as a panic in `Register` aborts every app deploy that lists itself until GovDAO rolls back. v0's "Register never panics" (`store.gno:71`) becomes a property each rules realm must keep, and the permanent realm cannot enforce it.
2. **A mistake in the permanent realm's API is permanent.** The prototype's `Tx` has no reverse range, no offset and no count, which v0's reads use (`reads.gno:60-73`). The rules cannot call out or handle coins. What `Tx` lacks on the day it ships, the store never has.
3. **Gas**, as above, with the scaling to v0's rules unknown.

Smaller ones: a realm that depends on the store's behaviour now trusts GovDAO's votes, not code it can read once; `ProposeCall` proposals carry a generic title; the first rules realm's path must be deployed with the permanent realm or someone else can take it.

## Alternatives considered

| Alternative | Why not |
|---|---|
| **Keep the monolith, name a successor** (the ADR's plan) | Cheapest gas, and the only one where the code is the contract. It fails the requirement on each point: an app's `init` imports v0 by path and can never call v1, so every app is listed again by hand or by claim; stars are lost or copied by paging `StarsOf`; a realm embedding `Block` shows "moved" for good. A successor can read v0, but v0 can never forward to it |
| **Versioned registry with events as the contract** ([gnotif](https://github.com/gfanton/gnotif/tree/72bd76a36a328c27858c80d0630a563ff2b6b3e4)) | Works when the reader is off-chain and follows events across `v<N>` paths. The store's readers are on-chain: gnoweb reads it with `vm/qrender` and `vm/qeval_json` and no indexer, and realms embed `Block` and `Badge`. Two of its ideas are used here: one packed string per record, and its event rules (emit from one path, attributes only ever added) |
| **Data realm + one live logic realm** (moul [`store`](https://github.com/moul/gno-contracts/tree/d4fac6f4c4d4338adc4aa7cab713a47f7aeb93f9/r/moul/x/upgrade/store), `SetLive`) | The entry points live in the logic realm, so the path apps import changes with every upgrade. Putting a facade in front fixes that and gives three realms and two crossings per call, with the caller forwarded as an argument. This proposal is that layout with the data realm folded into the facade |
| **Permanent facade holding an interface** (moul [`adminreg`](https://github.com/moul/gno-contracts/tree/d4fac6f4c4d4338adc4aa7cab713a47f7aeb93f9/r/moul/x/upgrade/adminreg)) | This proposal's base. Three changes: GovDAO accepts instead of an owner key; the implementation keeps no state; the interface is three generic methods, because a typed one could never gain a verb |
| **API as data** (moul [`schema`](https://github.com/moul/gno-contracts/tree/d4fac6f4c4d4338adc4aa7cab713a47f7aeb93f9/r/moul/x/upgrade/schema), `Call(verb, payload)` with a declared schema) | `Call` is taken; the declared schema and the diff on upgrade are not: they are more frozen code, and moul [reports](https://github.com/moul/gno-contracts/blob/d4fac6f4c4d4338adc4aa7cab713a47f7aeb93f9/r/moul/x/upgrade/schema/README.md#L40-L43) about 182,000 gas per dispatch against 9,400 for a typed entry point. Verb discovery could be a `Query` path |
| **GovDAO's own layout** (`r/gov/dao`: proxy at `proxy.gno:157`, state realms behind an allowlist at `memberstore/v0/memberstore.gno:182-190`) | The precedent for a swap by proposal. Its implementations hold state and receive the proxy's `realm` (`types.gno:298`), and the allowlist gives a realm standing access. Here access lasts one call |
| **`private = true` and redeploy in place** | Gives the deployer key the upgrade, and a private realm cannot hand out an object it declares, which a rules realm must |

## Open questions

1. **What does `Tx` need before it freezes?** Reverse range, offset and count at least. And `avl` or a B+ tree underneath: the choice is permanent.
2. **Facts or the `realm` itself?** The prototype gives the rules plain facts about the caller. GovDAO's proxy passes its `realm` through the interface instead, which would let the rules call other realms as the store. I think facts are the right default for a component whose code changes by vote, but it rules out a store that ever pays or calls out.
3. **Is the first rules realm live by a path constant, or by GovDAO's first vote?** The constant keeps dev chains and genesis simple and is the one place a deploy matters.
4. **Which entry points stay typed?** `Register` must. `Star`, `Unstar`, `Claim`, `SubmitRich` could be verbs.
5. **Taxonomy and thresholds: constants of the rules, or records a GovDAO verb edits?**
6. **A freeze rung?**
7. **Where do the unattributed 2 to 4M gas go**, and does the answer change the shape (fewer, larger `Tx` operations)?

## Prototype

| Path | What |
|---|---|
| `examples/gno.land/r/gnoland/storeproto/{store,tx}.gno` | the permanent realm |
| `.../storeproto/logic/v1`, `.../logic/v2` | two rules realms; v2 adds a field, a rule that needs a new index, and a verb |
| `.../storeproto/mono` | v1's rules and records in one realm, the gas baseline |
| `.../storeproto/probe`, `.../evil`, `.../testapp` | a rules realm that misbehaves on purpose, a realm nobody voted for, an app listing itself from `init` |
| `.../storeproto/tests/upgrade_test.gno`, `.../tests/filetests/` | 17 scenarios through the real `r/gov/dao`, 2 filetests |
| `.../storeproto/gas/filetests/` | 13 filetests pinning gas and storage for the three variants, and a `View` read |
| `examples/gno.land/p/gnoland/storeproto/record` | the record codec |
| `examples/gno.land/p/gnoland/storeproto/view/v1`, `.../view/v2` | the types each rules realm's `View` returns |
| `gno.land/pkg/integration/testdata/storeproto_upgrade.txtar` | the same story on a node, with the gas figures above |

```
cd examples && go run ../gnovm/cmd/gno test ./gno.land/r/gnoland/storeproto/... ./gno.land/p/gnoland/storeproto/... -v -print-runtime-metrics
go test ./gno.land/pkg/integration/ -run 'TestTestdata/storeproto_upgrade' -v -count=1
```

The prototype's rules are a few lines: a listing has a path, a title, a star count and a tagline. It validates nothing a real store must (titles reach markdown unsanitized), and it keys listings by slug where v0 keys them by path.
