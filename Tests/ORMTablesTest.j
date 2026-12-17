/*
 * ORMTablesTest.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// Every set of tables in the fixtures reads back as ORMKit's does
// (Tests/Fixtures/Tables.expected, Scripts/oracle.m), and what is not
// tables is refused as ORMKit refuses it.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <ORMRuntime/ORMTables.j>
@import "ORMFixtures.j"

@implementation ORMTablesTest : OJTestCase

- (CPDictionary)rulesOf:(ORMTables)tables
{
    var rules = @{},
        entities = [[tables rules] allKeys];

    for (var i = 0; i < entities.length; i++)
    {
        var each = [],
            listed = [[tables rules] objectForKey:entities[i]];

        for (var r = 0; r < listed.length; r++)
        {
            var rule = listed[r],
                said = @{ @"constraint": [rule constraint] || @"", @"kind": [[rule check] kind], @"asksAPlan": [[rule check] asksAPlan],
                          @"keys": [rule keys], @"deontic": [rule deontic] };

            if ([rule note] != nil)
                [said setObject:[rule note] forKey:@"note"];

            if ([rule remark] != nil)
                [said setObject:[rule remark] forKey:@"remark"];

            each.push(said);
        }

        [rules setObject:each forKey:entities[i]];
    }

    return rules;
}

- (CPArray)derivationsOf:(ORMTables)tables
{
    var derivations = [];

    for (var i = 0; i < [[tables derivations] count]; i++)
    {
        var derivation = [tables derivations][i];

        derivations.push(@{ @"text": [derivation text] || @"", @"root": [derivation root], @"target": [derivation target],
                            @"targets": [derivation targets], @"kind": [derivation kind], @"partial": [derivation partial],
                            @"backs": [derivation backs], @"plan": [[derivation plan] text] });
    }

    return derivations;
}

- (CPDictionary)joinedOf:(ORMTables)tables
{
    var joined = @{},
        names = [[tables joined] allKeys];

    for (var i = 0; i < names.length; i++)
    {
        var type = [[tables joined] objectForKey:names[i]],
            members = @{};

        for (var m = 0; m < [[type members] count]; m++)
        {
            var entity = [[type members][m] objectForKey:@"entity"];
            [members setObject:[type member:entity] forKey:entity];
        }

        [joined setObject:@{ @"hub": [type hub], @"members": members } forKey:names[i]];
    }

    return joined;
}

- (void)testEveryTablesReadBackAsORMKitsDo
{
    var expected = ORMFixtureList(@"Tables.expected");

    [self assertTrue:[expected count] > 0 message:@"Tables.expected has tables"];

    for (var i = 0; i < [expected count]; i++)
    {
        var entry = expected[i],
            file = [entry objectForKey:@"file"],
            error = nil,
            tables = [ORMTables tablesWithPropertyList:ORMFixtureList(file) error:@ref(error)];

        [self assertNotNull:tables message:file + @": " + [error localizedDescription]];
        [self assertTrue:[[tables propertyList] isEqual:[entry objectForKey:@"propertyList"]] message:file + @" property list"];
        [self assertTrue:[[self rulesOf:tables] isEqual:[entry objectForKey:@"rules"]] message:file + @" rules"];
        [self assertTrue:[[self derivationsOf:tables] isEqual:[entry objectForKey:@"derivations"]] message:file + @" derivations"];
        [self assertTrue:[[self joinedOf:tables] isEqual:[entry objectForKey:@"joined"]] message:file + @" joined"];
    }
}

/* Read back, as ORMKit's reading refuses. */
- (void)testWhatIsNoTablesIsRefused
{
    var plan = @{ @"entity": @"A", @"columns": [@{ @"title": @"A", @"node": @"n", @"path": @{ @"steps": [] }, @"trail": [] }] },
        cases = [
            [@"x", @"they are a dictionary."],
            [@{ @"format": 2 }, @"format 2 is not one this runtime reads (up to 1)."],
            [@{}, @"format (null) is not one this runtime reads (up to 1)."],
            [@{ @"format": 1, @"queries": [] }, @"queries are a dictionary, derivations a list."],
            [@{ @"format": 1, @"derivations": [@{ @"root": @"A", @"target": @"t", @"kind": @"guess", @"backs": [] }] },
             @"a derivation has its root, target, kind (value, object, objects, values or flag) and backs."],
            [@{ @"format": 1, @"derivations": [@{ @"root": @"A", @"target": @"t", @"kind": @"value", @"backs": [[@"B"]] }] },
             @"a derivation's way back is an entity and its keys."],
            [@{ @"format": 1, @"derivations": [@{ @"root": @"B", @"target": @"t", @"kind": @"flag", @"backs": [], @"plan": plan }] },
             @"a derivation's plan reads its root, and lists it and what it derives."],
            [@{ @"format": 1, @"rules": @{ @"A": [@{ @"check": @{ @"not": [@{ @"present": @"a" }, @{ @"present": @"b" }] } }] } },
             @"not is of one check."],
            [@{ @"format": 1, @"rules": @{ @"A": [@{ @"check": @{ @"count": [], @"atMost": @"1" } }] } },
             @"a count is at most, or exactly, a number."],
            [@{ @"format": 1, @"rules": @{ @"A": [@{ @"check": @{ @"ring": [@"loopy"], @"key": @"k" } }] } },
             @"a ring check is of ring properties, over a key."],
            [@{ @"format": 1, @"rules": @{ @"A": [@{ @"check": @{ @"within": @"a", @"ranges": [@{ @"min": @"0" }] } }] } },
             @"within is of a key, and ranges of numbers."],
            [@{ @"format": 1, @"rules": @{ @"A": [@{ @"check": @{ @"guess": @"a" } }] } }, @"guess is no check."],
            [@{ @"format": 1, @"rules": @{ @"A": [@{ @"keys": [3], @"check": @{ @"present": @"a" } }] } },
             @"a rule is a dictionary, its keys names."],
            [@{ @"format": 1, @"rules": @{ @"A": @"x" } }, @"a rule is a dictionary, its keys names."],
            [@{ @"format": 1, @"ruleBacks": @{ @"A": [[@"B", @"k"]] } }, @"a rule's way back is an entity and its keys."],
            [@{ @"format": 1, @"joined": @{ @"C": @{ @"hub": @"H", @"members": [@{ @"entity": @"M" }], @"properties": @{} } } },
             @"a joined type is its hub, its members and its properties."],
            [@{ @"format": 1, @"seeds": [@{ @"entity": @"A", @"key": [] }] },
             @"a seed is an entity, its key, its values and its relationships."]
        ];

    for (var i = 0; i < cases.length; i++)
    {
        var error = nil,
            tables = [ORMTables tablesWithPropertyList:cases[i][0] error:@ref(error)];

        [self assertNull:tables message:cases[i][1]];
        [self assert:@"Not the model's tables: " + cases[i][1] equals:[error localizedDescription]];
    }

    /* A plan's error is the plan's. */
    var error = nil;

    [self assertNull:[ORMTables tablesWithPropertyList:@{ @"format": 1, @"queries": @{ @"Q": @"x" } } error:@ref(error)]];
    [self assert:@"Not a query plan: a plan is a dictionary." equals:[error localizedDescription]];
}

/* Registered tables are found by name; nil unregisters. */
- (void)testTablesAreFoundByName
{
    var tables = [ORMTables tablesOfModel:@"Mine" queries:nil derivations:nil];

    [ORMTables registerTables:tables named:@"Mine"];
    [self assert:tables equals:[ORMTables tablesNamed:@"Mine" error:nil]];

    [ORMTables registerTables:nil named:@"Mine"];

    var error = nil;

    [self assertNull:[ORMTables tablesNamed:@"Mine" error:@ref(error)]];
    [self assert:@"Not the model's tables: no bundle has Mine.ormplans." equals:[error localizedDescription]];
}

@end
