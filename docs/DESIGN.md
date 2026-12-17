# Design

ORMKit for Cappuccino is a translation of ORMKit's `ORMRuntime`, file by
file (see `CLAUDE.md` for how). This file says what was decided, what each
object is for, and what is not here yet.

## Decisions

- **ORMKit arbitrates, by an oracle.** The tests do not restate what
  ORMKit does: `Scripts/oracle.m` links ORMKit's `ORMRuntime.framework`,
  runs it over the fixtures, and writes its answers as property lists; each
  test makes the same inputs in Objective-J and compares. The fixtures are
  ORMKit's samples and the models of its form tests, put through
  `ormtool` (`Scripts/fixtures.sh`), with hand-made ones for what those do
  not reach (`Plans/Language.plans`, `Tables/Handmade.ormplans`,
  `Forms/Handmade/Receive.ormform`, `Flows/Purchasing.ormflow`,
  `Served.scenarios`, `FormService.scenarios`). Only those
  are committed; the rest is made from the ORMKit release `ORMKit.pin`
  names, in CI on Linux (ORMKit's GNUstep build), on the Mac from a build
  of ORMKit. ORMKit answers the same on both, but for the cases marked
  `unsettled` (below).
- **A service by replay.** ODataKit for Cappuccino has no service, so a
  plan's reading over OData is tested on what ORMKit read: the oracle
  serves `Served.scenarios`' population with ODataKit's `ODataService`,
  reads each plan through ORMKit's cursor, and records every exchange (the
  URL, the status, the body) and every page. The test's transport answers
  those URLs with those bodies; a URL ORMKit did not ask is answered 404,
  so the requests must match to the byte. The scenarios' plans are written
  as ORMKit's planner writes them (a bag's group by its identifier, a
  correlated join a definition).
- **A form's source by script.** ORMFormService is asked what a session
  asks (read, choices, find, save one anchor or several) over a transport
  that answers each request with the next answer of a script
  (`FormService.scenarios`); the oracle runs ORMKit's over the same, and
  keeps the requests and the answers. A form's own requests and saves are
  compared on the oracle's sample values (`FormRequests.expected`): each
  element's of its type, each repeat two keyed rows, so no key is made at
  random.
- **A property list holds no nil.** Where ORMKit answers nil, the oracle
  writes `(nil)`, and the test does too. A refusal of the form's own is
  said under `(form)`, not `""`: the fork's XML reader takes an empty key
  for `false`.
- **Asynchronous only.** ORMKit's session has a waiting form of each step
  (the run loop turning); a page cannot wait, so only the completion forms
  are here. A source answers each completion once, at once or later.
- **Completions are functions; their work is methods.** A source's answer
  comes to a function, as the API needs; what is done with it
  (`-takeRead:etag:`, `-takeThrough:`…) is a method of the session.
- **Resources are read synchronously**, as FreeCoreData reads a `.momd`:
  `+tablesNamed:`, `+formNamed:`, `+flowNamed:` read once and keep what
  they read; registering one under the name comes first.
- **Values matched to ORMKit's quirks.** Decimals are read from the text's
  numeric prefix; dates leniently (one-digit fields, a zone in any of
  ISO 8601's forms), the Julian calendar before 1582-10-15; integers clamp
  at 64 bits; doubles are written `%0.16g`. These are what ORMKit's
  Foundation does, and the oracle pins them.

## Objects

**ORMQueryPlan** (information holder). Knows a plan: its steps, paths,
values, conditions, definitions, columns and sorts. Does: reads one from a
property list and writes it back; says it; binds parameters; says the
trails it reads and whether it lists or orders the object read.
Collaborates with: ORMTables, ORMForm, ORMValidator.

**ORMTables** (structurer). Knows a model's tables: queries, stored
derivations, rules and their checks, joined types, seeds, and keys of a
later format kept as they are. Does: reads and writes them; seeds a
context. Decides: whether a table is one it can read. Collaborates with:
ORMValidator, Core Data's entities.

**ORMValidator** (service provider). Knows the tables and its plan
checker. Decides: whether an object holds a rule (present, true, all, any,
not, count, sets, ring, unique, compare, within; a plan through the
checker). Does: gathers an object's violations, deontic or not, into
Core Data's validation error. Collaborates with: ORMTables,
`CPManagedObject(ORMValidator)` (an object's violation, its uniqueness).

**ORMFormElement** (information holder). Knows an element of a form: its
name, kind, type, column, role, label, hint, items, path, group, subtype,
what it identifies, its aggregate and its own read. Does: an item's label.

**ORMForm** (structurer). Knows a form's contract: its elements, read,
choices and identify plans, repeats, parts, groups, action and messages.
Does: makes its instance (given values, a row read, own reads,
aggregates); says the plan for a reference's choices or for finding one.
Decides: at which element a refusal is said, and in what words.
Collaborates with: ORMQueryPlan, ORMFormValues' functions.

**ORMFormSession** (coordinator). Knows a form being filled in: its values,
the object's key, what was last read and its version, the other anchors',
the last save's errors and key. Does: opens, sets values (finding
references, reading what shows through them), asks choices, saves and
reads back, or hands the values to a submitting function. Collaborates
with: ORMForm, its source (which reads, finds and saves).

**ORMFlowSession** (controller). Knows a flow's screens, entries and ways,
the steps open, and what each left screen had. Decides: where a way leads
and what it gives (a row, a result, an earlier screen's value). Does:
begins at an entry, takes ways. Collaborates with: ORMFlowStep,
ORMFlowWay (information holders).

**ORMTuple** (information holder). Knows a row's values and a key of
them, a text in which equal values (a number and a decimal of one value,
nil and CPNull) are the same. Does: is equal to a tuple of the same key.
Collaborates with: dictionaries, which key rows by it.

**ORMWindow** (structurer). Knows one group's tuples for an aggregate over
a window: sorted by the key column once, with running counts and sums and
a table of the best value of every run, for max and min. Does: the
aggregate of the tuples whose key compares with a bound, or two (a binary
search, not a pass over the group). Collaborates with: the order it is
given, `ORMWindowsOf` (a window for each part's tuples).

**ORMBatch** (information holder). Knows the objects a cursor read and
what was read for them by name. **ORMFilterCursor**,
**ORMBindJoinCursor** (service providers): a batch's objects an evaluator
keeps; a batch with what a read answered for it. **ORMPageReader**,
**ORMUnionReader** (coordinators): pages of rows from cursors or from
variants, none twice, sorted where the input is not. **ORMSeek**
(information holder): the order a scan reads in, and what comes after an
object. A cursor, an evaluator and a page source are roles (ORMKit's
protocols), said in `ORMCursor.j`'s comments; their completions are
functions, what they do a method.

**ORMQueryOData** (service provider). Knows a plan's requests to an OData
service of a Core Data model: the filter, select, expand, order and
compute, the joins made first, the page joins, the correlated joins read
whole, the bags (aggregated by the service where it can, else their rows
read), the grafts, the checks on the answers, and the notes of what OData
cannot say. Does: lowers the plan (`-lower`, `-lower:`), says the requests
(`-requestText`, `-queryText`, `-URLWithServiceRoot:error:`), narrows a
join, a bag or a graft to a page's values, makes the cursor. Decides: what
the filter says and what is checked on the answers; whether a join is read
page by page; whether the service aggregates a bag. Collaborates with:
ODataKit's expressions and builder, ORMODataRows, ORMQueryODataCursor.

**ORMODataRows** (service provider). Knows what the plan needs of the
service's answers (JSON). Decides: whether a condition holds of an
answered object, its members and bindings (joins' and bags' answers by
name). Does: a row of an answered object, its windows and aggregates.
Collaborates with: ORMODataObject (an answered object of an entity),
ORMWindow.

**ORMQueryODataCursor** (coordinator). Knows the request, the transport
and the service's root. Does: GETs (following next links), the joins made
first, a page of objects after the last (the seek) or by offset, a join's,
a bag's and a graft's reads for a page, a page join's semijoin; the tree
of cursors (ORMODataScan, ORMODataSemiJoin, ORMBindJoinCursor,
ORMFilterCursor) under an ORMPageReader, or a union's ORMUnionReader. An
exchange's target is the cursor itself, the completion in its context.
**ORMQueryODataJoin**, **ORMODataLevel**, **ORMODataGraft** (information
holders): a join's request and how it is narrowed; a level's select and
expand; a collection read once for each page's owners.

**ORMForm (ORMService)**. Does: a form's read, repeats, choices and finding
as ORMQueryOData requests; its save as an ORMFormRequest (information
holder: method, path, headers, a JSON body written by ODataKit's
`OISJSONText`); its action's; what an error body says by element. The save
is made by an **ORMFormSave** (structurer, not in ORMKit, whose method of
two hundred lines it is): knows the instance, the original, the entity and
subtype saved and a body by owned group; decides whether the object is new
and what of each element is sent (a value, a bound reference, a set of
choices or its delta, a repeat's rows or their delta).

**ORMFormService** (service provider, ORMFormSource). Knows the service's
root, the model and the transport. Does: reads a form (its own reads and
repeats with it) a page at a time, choices, finds a reference, saves one
anchor (POST, PATCH with If-Match, or the action) or several as a `$batch`
of one change set, and says the refusals by element. An exchange's
completion is its context. `ORMFormSession -useServiceRoot:model:transport:`
makes one its source.

Free functions are value arithmetic only: `ORMFormValues.j` reads and
writes an element's text (`ORMFormValue`, `ORMFormText`,
`ORMFormDecimalOf`…), `ORMQueryPlan.j` says and tests property list values
(`ORMPlanSaid`, `ORMPlanIs…`) and computes a value's function
(`ORMPlanApply`: arithmetic, rounding, dates in UTC, in ICU's calendar,
Julian before 15 October 1582), with what it shares with the forms
(`ORMPlanDateOf`, `ORMPlanNumberText`, `ORMPlanDecimalOf`: a decimal of
a double's sixteen digits, as `-[NSNumber decimalValue]` on Apple).

## Translated

| ORMKit                    | Here                      |
| ------------------------- | ------------------------- |
| ORMQueryPlan.m            | ORMQueryPlan.j            |
| ORMTables.m               | ORMTables.j, without running queries |
| ORMValidator.m            | ORMValidator.j            |
| ORMFormValues.m           | ORMFormValues.j           |
| ORMForm.m                 | ORMForm.j                 |
| ORMFormSession.m          | ORMFormSession.j, asynchronous; a source given |
| ORMFlowSession.m          | ORMFlowSession.j          |
| ORMTuple.m                | ORMTuple.j, keyed by a text of its values |
| ORMWindow.m               | ORMWindow.j               |
| ORMCursor.m               | ORMCursor.j; one thread, so no locks |
| ORMQueryInterpreter.m     | ORMQueryInterpreter.j: ORMQueryResult only |
| ORMQueryOData.m           | ORMQueryOData.j: answers are JSON objects, not dictionaries; identity maps are `Map`s |
| ORMForm+Service.m         | ORMForm+Service.j: bodies are JSON objects; the save made by ORMFormSave |
| ORMFormService.m          | ORMFormService.j: answers and bodies are JSON text |

## Not here yet

- The interpreter: ORMQueryInterpreter, ORMQueryPlanChecker (plan rules
  are checked only by a checker given); running a query of the tables
  against the app's own context.
- The app's own store as a source: ORMForm+Store and ORMFormStore. Not
  planned: the apps this is for read and save through their service.
- ORMSaveHook and ORMJoinedObject.

## Bugs matched or worked around

- `ORMKIT:` ORMKit's `ORMFormValue` takes a decimal from the text's
  numeric prefix ("12abc" is 12, "-" is 0). Matched in
  `ORMFormValues.j` until ORMKit refuses such text.
- `unsettled` in `FormValues.cases`: four cases ORMKit answers differently
  on Apple and GNUstep. Three are the decimal-prefix bug above
  (`"2026-11-10T08:30:15.25Z"` is 2026 on Apple, 2026.25 on GNUstep; `"-"`
  0 and NaN); one is GNUstep writing a real in a property list with
  sixteen digits, so a double of seventeen comes back another
  (gnustep-patches' `plist-real-precision`). Not compared until they are
  fixed.
- `unsettled` in `Computing.cases`: three cases. In two, GNUstep makes a
  decimal of a double with six digits (`round(123456.789, 2)` is 123457;
  gnustep-patches' `decimal-from-double`). In one, GNUstep's decimal
  quotient keeps 35 digits where Apple's and Cappuccino's keep 38
  (`divide(1, 3)`); not yet patched.
- `CAPPUCCINO:` the fork's `CPDecimalCompare` takes every zero for NaN, so
  NaN is tested with `CPDecimalIsNotANumber` (`ORMFormValues.j`,
  `ORMForm.j`).
- `CAPPUCCINO:` the fork's `CPDecimalSubtract()` makes 0 - 0 a negative
  zero, ordered below 0: a window's sum of nothing, a negated decimal 0.
  Fixed in the fork (`fix/decimal-subtract-zero`); until FreeCoreData for
  Cappuccino's pin has it, `ORMPlanDecimalDifference` answers x - 0 with x.
- `CAPPUCCINO:` the Objective-J compiler compiles `(a ? b : c) ? d : e`
  as `a ? b : (c ? d : e)`: such a condition gets a variable
  (`ORMWindow.j`).
- Cappuccino's XML property list reader takes `<key></key>` for the key
  `false` (`CFPropertyList.js`: `TEXT_CONTENT` of no text is `false`; a
  `<string>` is guarded, a `<key>` not). To fix in the fork; meanwhile the
  oracle says the form's own refusals under `(form)`.
