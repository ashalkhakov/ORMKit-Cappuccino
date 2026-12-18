# ORMKit for Cappuccino

The runtime of an [ORMKit](https://github.com/ashalkhakov/ORMKit) model,
in the browser: ORMKit's `ORMRuntime` translated into Objective-J, over
[FreeCoreData for Cappuccino](https://github.com/ashalkhakov/FreeCoreData-Cappuccino).

ORMKit models a domain in Object-Role Modeling and writes what an app
needs to run it as tables: its queries as plans, its rules as checks, its
forms and flows as contracts (ORMKit's `docs/RUNTIME.md`). This framework
reads those tables and runs them, without the model:

- **ORMQueryPlan** reads a plan as `ormtool` writes it, says it, binds its
  parameters.
- **ORMTables** reads a model's `.ormplans`: its queries, its stored
  derivations, its rules, its joined types, and the seed objects a store
  starts with.
- **ORMValidator** checks a Core Data object against the model's rules and
  says what it violates, as a validation error Core Data's save refuses
  with.
- **ORMForm** reads a form's `.ormform`: its elements, choices, repeats and
  the other forms it is saved with; makes its instance; and says each
  refusal at the element it is of.
- **ORMFormSession** is a form being filled in: it opens, offers choices,
  finds references, and saves through a source, all asynchronously: the
  model's OData service (**ORMFormService**), or one of the app's.
- **ORMQueryOData** reads a plan from an OData service, a page at a time:
  its filter, joins and aggregates as the service's requests, the rest
  checked on the answers.
- **ORMFlowSession** goes through a flow's screens (`.ormflow`): where each
  way leads and what it gives.

## Using it

```objj
@import <CoreData/CoreData.j>
@import <ORMRuntime/ORMRuntime.j>

// The model's rules, in a save:
var validator = [ORMValidator validatorNamed:@"Fleet" error:nil],
    error = nil;

if (![validator validate:vehicle error:@ref(error)])
    ... [error userInfo] has the rules violated ...

// A form, against the model's OData service (or [session useSource:] for
// a source of the app's):
var form = [ORMForm formNamed:@"RecordFillUp" error:nil],
    session = [[ORMFormSession alloc] initWithForm:form given:@{ @"vehicle": vehicleKey }];

[session useServiceRoot:[CPURL URLWithString:@"/odata/"] model:model transport:nil];
[session openWithCompletion:function(error)
{
    [session setValue:@"12345" forElement:@"mileageQuantity" completion:function()
    {
        [session saveWithCompletion:function(saved, error)
        {
            if (!saved)
                ... [session errors], by element ...
        }];
    }];
}];

// Several objects edited at once (a catalog's rows, a session each),
// saved as one change set: the sessions share one source.
var service = [[ORMFormService alloc] initWithServiceRoot:[CPURL URLWithString:@"/odata/"] model:model transport:nil];

[first useSource:service];
[second useSource:service];
...
[ORMFormSession saveSessions:[first, second] completion:function(saved, error)
{
    if (!saved)
        ... each session's [session errors], by element ...
}];
```

The tables are the app's resources, beside its `.momd`: `ormtool coredata
--validation` writes `<Model>.ormplans`, `ormtool xforms` the forms'
`.ormform` and the flow's `.ormflow`.

## Building and testing

The checkouts lie side by side: this one, FreeCoreData for Cappuccino (the
Core Data framework, Foundation and the tools) and ODataKit for Cappuccino.

```sh
Scripts/setup.sh
Scripts/run-tests.sh
jake                        # Build/Release/ORMRuntime
```

The tests compare with what ORMKit's own runtime answers of the same
tables: `Scripts/fixtures.sh` and `Scripts/oracle.sh` make them from
ORMKit (CI from the release `ORMKit.pin` names; see `CLAUDE.md`).

## Licence

LGPL 2.1 (`LICENSE`), as ORMKit.
