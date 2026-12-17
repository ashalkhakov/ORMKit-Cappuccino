/*
 * ORMValidatorTest.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// The validator says of each scenario's objects what ORMKit's does
// (Tests/Fixtures/Validation.scenarios and .expected, Scripts/oracle.m):
// the same violations, in the same order and words, and the same answer
// of each check.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>
@import <OJUnit/OJTestCase.j>
@import <ORMRuntime/ORMValidator.j>
@import "ORMFixtures.j"

@implementation ORMValidatorTest : OJTestCase
{
    CPManagedObjectContext _context;
}

/* A scenario's value as the attribute holds it: { decimal = text; } a
   decimal. */
- (id)valueOf:(id)given
{
    if (ORMPlanIsDictionary(given) && [given objectForKey:@"decimal"] != nil)
        return [CPDecimalNumber decimalNumberWithString:[given objectForKey:@"decimal"]];

    return given;
}

/* The scenario's objects in a new context, by their ids. */
- (CPDictionary)objectsOf:(CPDictionary)scenario
{
    var url = [CPURL URLWithString:@"file://" + encodeURI(process.cwd()) + @"/Tests/Fixtures/" + [scenario objectForKey:@"model"]],
        model = [[CPManagedObjectModel alloc] initWithContentsOfURL:url],
        coordinator = [[CPPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];

    [self assertNotNull:model message:[scenario objectForKey:@"model"]];
    [coordinator addPersistentStoreWithType:CPInMemoryStoreType configuration:nil URL:nil options:nil error:nil];
    _context = [[CPManagedObjectContext alloc] initWithConcurrencyType:CPMainQueueConcurrencyType];
    [_context setPersistentStoreCoordinator:coordinator];

    var objects = @{},
        items = [scenario objectForKey:@"objects"];

    for (var i = 0; i < items.length; i++)
    {
        var item = items[i],
            object = [CPEntityDescription insertNewObjectForEntityForName:[item objectForKey:@"entity"] inManagedObjectContext:_context],
            values = [item objectForKey:@"values"],
            keys = [values allKeys];

        for (var k = 0; k < keys.length; k++)
            [object setValue:[self valueOf:[values objectForKey:keys[k]]] forKey:keys[k]];

        [objects setObject:object forKey:[item objectForKey:@"id"]];
    }

    for (var i = 0; i < items.length; i++)
    {
        var item = items[i],
            object = [objects objectForKey:[item objectForKey:@"id"]],
            refs = [item objectForKey:@"refs"],
            keys = [[refs allKeys] sortedArrayUsingSelector:@selector(compare:)];

        for (var k = 0; k < keys.length; k++)
        {
            var ref = [refs objectForKey:keys[k]];

            if (ORMPlanIsArray(ref))
            {
                for (var r = 0; r < ref.length; r++)
                    [[object mutableSetValueForKey:keys[k]] addObject:[objects objectForKey:ref[r]]];
            }
            else
                [object setValue:[objects objectForKey:ref] forKey:keys[k]];
        }
    }

    for (var i = 0; i < items.length; i++)
        if (ORMPlanBool([items[i] objectForKey:@"deleted"]))
            [_context deleteObject:[objects objectForKey:[items[i] objectForKey:@"id"]]];

    return objects;
}

- (CPDictionary)said:(CPError)violation of:(CPManagedObject)object
{
    var info = [violation userInfo],
        said = @{ @"code": [violation code], @"description": [violation localizedDescription],
                  @"constraint": [info objectForKey:@"ORMConstraint"], @"keys": [info objectForKey:@"ORMKeys"],
                  @"verbalization": [info objectForKey:@"ORMVerbalization"],
                  @"ofTheObject": [info objectForKey:CPValidationObjectErrorKey] === object };

    if ([info objectForKey:CPValidationKeyErrorKey] != nil)
        [said setObject:[info objectForKey:CPValidationKeyErrorKey] forKey:@"key"];

    return said;
}

- (CPArray)violationsSaid:(CPArray)violations of:(CPManagedObject)object
{
    var said = [];

    for (var i = 0; i < violations.length; i++)
        said.push([self said:violations[i] of:object]);

    return said;
}

/* Each mismatch, said: the test fails once, with all of them. */
- (void)expect:(id)expected equals:(id)actual where:(CPString)where into:(CPArray)mismatches
{
    if (!(expected === actual || (expected != nil && expected.isa && [expected isEqual:actual])))
        mismatches.push(where + @": expected " + ORMPlanSaid(expected) + @" but was " + ORMPlanSaid(actual));
}

- (void)testEveryScenarioIsJudgedAsORMKitJudgesIt
{
    var mismatches = [],
        scenarios = ORMFixtureList(@"Validation.scenarios"),
        expected = ORMFixtureList(@"Validation.expected");

    [self assert:[scenarios count] equals:[expected count]];

    for (var s = 0; s < scenarios.length; s++)
    {
        var scenario = scenarios[s],
            name = [scenario objectForKey:@"name"],
            objects = [self objectsOf:scenario],
            tables = [ORMTables tablesWithPropertyList:ORMFixtureList([scenario objectForKey:@"tables"]) error:nil],
            validator = [[ORMValidator alloc] initWithTables:tables],
            validated = [expected[s] objectForKey:@"validated"];

        [self assertNotNull:tables message:name];

        for (var i = 0; i < validated.length; i++)
        {
            var entry = validated[i],
                where = name + @" " + [entry objectForKey:@"id"],
                object = [objects objectForKey:[entry objectForKey:@"id"]];

            [self expect:[entry objectForKey:@"alethic"] equals:[self violationsSaid:[validator violationsOf:object deontic:NO] of:object]
                   where:where + @" alethic" into:mismatches];
            [self expect:[entry objectForKey:@"deontic"] equals:[self violationsSaid:[validator violationsOf:object deontic:YES] of:object]
                   where:where + @" deontic" into:mismatches];

            var error = nil,
                valid = [validator validate:object error:@ref(error)];

            [self expect:!![entry objectForKey:@"valid"] equals:valid where:where + @" valid" into:mismatches];

            if (!valid)
            {
                [self expect:[entry objectForKey:@"code"] equals:[error code] where:where + @" code" into:mismatches];
                [self expect:[entry objectForKey:@"description"] equals:[error localizedDescription] where:where + @" description"
                        into:mismatches];
            }
        }

        var checks = [scenario objectForKey:@"checks"],
            answers = [expected[s] objectForKey:@"checks"];

        for (var i = 0; i < checks.length; i++)
        {
            var check = [ORMRuleCheck checkWithPropertyList:checks[i][1] error:nil];

            [self expect:!!answers[i] equals:[validator check:check holdsOf:[objects objectForKey:checks[i][0]]]
                   where:name + @" check " + i + @" on " + checks[i][0] + @": " + [checks[i][1] description] into:mismatches];
        }
    }

    [self assert:@"" equals:mismatches.join(@"\n")];
}

/* With no plan checker, a rule whose check asks a plan is left to whoever
   saves; with one, it is asked. */
- (void)testAPlanCheckIsAskedOfTheChecker
{
    var scenario = ORMFixtureList(@"Validation.scenarios")[1],
        objects = [self objectsOf:scenario],
        tables = [ORMTables tablesWithPropertyList:ORMFixtureList(@"Company/Company.ormplans") error:nil],
        validator = [[ORMValidator alloc] initWithTables:tables],
        employee = [objects objectForKey:@"e1"];

    [self assertNull:[validator planChecker]];
    [self assert:[] equals:[validator violationsOf:employee deontic:YES]];

    var checker = [[ORMTestPlanChecker alloc] init];

    [checker setAnswer:YES];
    [validator setPlanChecker:checker];

    var violations = [validator violationsOf:employee deontic:YES];

    [self assert:1 equals:[violations count]];
    [self assert:@"Lives near work" equals:[[violations[0] userInfo] objectForKey:@"ORMConstraint"]];
    [self assert:@"Employee" equals:[[checker asked] entityName]];

    [checker setAnswer:NO];
    [self assert:[] equals:[validator violationsOf:employee deontic:YES]];
}

@end

/* A plan checker that answers what it is told to, and keeps the plan it
   was asked of. */
@implementation ORMTestPlanChecker : CPObject
{
    BOOL         _answer @accessors(property=answer);
    ORMQueryPlan _asked  @accessors(readonly, getter=asked);
}

- (BOOL)plan:(ORMQueryPlan)plan holdsOf:(CPManagedObject)object
{
    _asked = plan;
    return _answer;
}

@end
