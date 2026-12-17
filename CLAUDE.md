# ORMKit for Cappuccino

A translation of ORMKit's runtime (`../NativeORM2/ORMRuntime`, LGPL 2.1)
into Objective-J: what an app built from an ORM model runs in the browser,
the plans, rules, forms and flows `ormtool` writes as tables, over a Core
Data model of FreeCoreData for Cappuccino (`../FreeCoreData-Cappuccino`).
`ORMRuntime/` is the framework, `Tests/` its OJTest suite. `docs/DESIGN.md`
has the decisions, an object card per class and what is translated; keep
it current.

## Translating

- A file here is the translation of the file of the same name in
  `../NativeORM2/ORMRuntime` (`.j` for `.m`; the header's comments go with
  the methods). ORMKit's class, method and constant names are kept;
  Foundation's and Core Data's are Cappuccino's (`CP` for `NS`). Keep
  classes, methods and their order one to one, so an ORMKit commit can be
  carried over as a diff.
- Each file starts with the header the others have: what it is translated
  from, ORMKit's copyright line, `SPDX-License-Identifier: LGPL-2.1-only`.
- ORMKit arbitrates. `Scripts/oracle.m` runs ORMKit's own ORMRuntime over
  the fixtures and writes what it answers (`Tests/Fixtures/*.expected`);
  the tests make the same inputs and compare. When a test is red, the
  translation is wrong, not the oracle. A new class gets its oracle and
  its test together.
- What is left for later is marked `// LATER: <what>` where it would be.
- `../FreeCoreData-Cappuccino/CLAUDE.md` lists Objective-J's traps. Those
  met here: a message to nil answers nil, so `[x count] === 0` is false for
  nil (write `!([x count] > 0)`); nil `===` nil is true, where
  `-isEqualToString:` to nil is NO; `||` skips `""`, where `?:` keeps it;
  `function` is no name for a parameter; a file's top-level `var` is its
  own, a `function` declaration everyone's, and none may take a name
  another file's global has (the compiler's "Internal inconsistency, var
  or scope is not the same"); a conditional that is another's condition,
  `(a ? b : c) ? d : e`, compiles as `a ? b : (c ? d : e)`: give it a
  variable.
- An error comes back through `@ref`: `- (id)thing:(@ref)error`, set with
  `@deref(error) = …` after `if (error)`.
- No blocks but where an API needs one: the session's completions are
  functions, as a source's answers are; what they do is a method.
- There is one thread and nothing may wait: the session is asynchronous
  only. Resources (`.ormplans`, `.ormform`, `.ormflow`) are read
  synchronously, as a model's `.momd` is.
- A bug in ORMKit is fixed there, and matched here until it is, marked
  `// ORMKIT: <what>`. One in FreeCoreData or ODataKit for Cappuccino is
  fixed there. One in Cappuccino is fixed in the fork
  (`../Cappuccino-fork`); until it is, the workaround is marked
  `// CAPPUCCINO: <what>`. Each is listed in `docs/DESIGN.md`.

## Testing

```sh
Scripts/setup.sh            # once: Frameworks/ from the checkouts beside this one
Scripts/run-tests.sh        # every Tests/*Test.j; -v shows the failures
Scripts/run-tests.sh -v Tests/ORMFormTest.j
jake debug                  # the framework, Build/Debug/ORMRuntime
```

What the tests compare with is made from ORMKit, not committed (only the
hand-made fixtures are): ORMKit's sample models put through `ormtool`, and
what ORMKit's own runtime answers of them. On the Mac, with ORMKit built
in `../NativeORM2` (`build/DerivedData`):

```sh
Scripts/fixtures.sh         # the samples' tables and models
Scripts/oracle.sh           # what ORMKit answers of them
```

CI makes them on Linux, from the ORMKit release `ORMKit.pin` names (its
sources for the models, its GNUstep build for `ormtool` and the oracle).
Moving the pin moves what the port must answer.

A value case ORMKit answers differently on Apple and on GNUstep is marked
`unsettled` in `Tests/Fixtures/FormValues.cases`, with the bug that makes
it so, and not compared until that bug is fixed.
