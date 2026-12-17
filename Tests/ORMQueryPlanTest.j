/*
 * ORMQueryPlanTest.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// Every plan in the fixtures, read back, answers what ORMKit's does
// (Tests/Fixtures/Plans.expected, Scripts/oracle.m).

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <ORMRuntime/ORMQueryPlan.j>
@import "ORMFixtures.j"

@implementation ORMQueryPlanTest : OJTestCase

- (void)testEveryPlanAnswersWhatORMKitsDoes
{
    var expected = ORMFixtureList(@"Plans.expected"),
        lists = @{};

    [self assertTrue:[expected count] > 0 message:@"Plans.expected has plans"];

    for (var i = 0; i < [expected count]; i++)
    {
        var entry = expected[i],
            file = [entry objectForKey:@"file"],
            where = file + @" " + [[entry objectForKey:@"at"] componentsJoinedByString:@"/"];

        if ([lists objectForKey:file] == nil)
            [lists setObject:ORMFixtureList(file) forKey:file];

        var error = nil,
            plan = [ORMQueryPlan planWithPropertyList:ORMFixtureAt([lists objectForKey:file], [entry objectForKey:@"at"]) error:@ref(error)];

        [self assertNotNull:plan message:where + @": " + [error localizedDescription]];
        [self assert:[entry objectForKey:@"text"] equals:[plan text] message:where + @" text"];
        [self assertTrue:[[plan propertyList] isEqual:[entry objectForKey:@"propertyList"]] message:where + @" property list"];
        [self assert:[entry objectForKey:@"parameterNames"] equals:[plan parameterNames] message:where + @" parameters"];

        var trails = [entry objectForKey:@"trailsFromRead"];

        if (trails == nil)
            [self assertNull:[plan trailsFromRead] message:where + @" trails"];
        else
            [self assert:trails equals:[plan trailsFromRead] message:where + @" trails"];

        [self assert:!![entry objectForKey:@"listsTheObjectRead"] equals:[plan listsTheObjectRead] message:where + @" lists the object read"];
        [self assert:!![entry objectForKey:@"ordersItsRows"] equals:[plan ordersItsRows] message:where + @" orders its rows"];
    }
}

/* Read back, as ORMKit's reading refuses. */
- (void)testWhatIsNoPlanIsRefused
{
    var cases = [
            [@"x", @"a plan is a dictionary."],
            [@{ @"entity": @"1x", @"columns": [] }, @"1x is no entity's name."],
            [@{ @"entity": @"A", @"condition": @{ @"kind": @"nope" } }, @"nope is no kind of condition."],
            [@{ @"entity": @"A", @"condition": @{ @"kind": @"compare", @"comparison": @"~" } }, @"~ is no comparison."],
            [@{ @"entity": @"A", @"condition": @{ @"kind": @"notNull", @"path": @{ @"steps": [@{ @"key": @"a-b" }] } } },
             @"a-b is no property's or entity's name."],
            [@{ @"entity": @"A", @"condition": @{ @"kind": @"matches", @"definition": @"s" } }, @"s is no set defined before it is used."],
            [@{ @"entity": @"A", @"columns": [@{ @"title": @"t", @"node": @"n", @"value": @{ @"apply": @"add", @"to": [] } }] },
             @"add is no function of 0 values."],
            [@{ @"entity": @"A", @"variants": [@{ @"entity": @"A" }] }, @"its variants are a list of two or more plans."]
        ];

    for (var i = 0; i < cases.length; i++)
    {
        var error = nil,
            plan = [ORMQueryPlan planWithPropertyList:cases[i][0] error:@ref(error)];

        [self assertNull:plan];
        [self assert:@"Not a query plan: " + cases[i][1] equals:[error localizedDescription]];
        [self assert:ORMQueryPlanErrorDomain equals:[error domain]];
    }
}

/* A parameter's value put in its place; none, and the plan is not made. */
- (void)testParametersAreBound
{
    var list = @{ @"entity": @"Vehicle", @"columns": [],
                  @"condition": @{ @"kind": @"compare", @"comparison": @"=",
                                   @"left": @{ @"path": @{ @"steps": [@{ @"key": @"plate" }] } },
                                   @"right": @{ @"parameter": @"plate", @"type": @"String" } } },
        plan = [ORMQueryPlan planWithPropertyList:list error:nil];

    [self assert:[@"plate"] equals:[plan parameterNames]];
    [self assert:@"read Vehicle\nwhere plate = $plate" equals:[plan text]];

    var bound = [plan planBinding:@{ @"plate": @"AB 'C'" } error:nil];

    [self assert:@"read Vehicle\nwhere plate = 'AB ''C'''" equals:[bound text]];
    [self assert:[] equals:[bound parameterNames]];

    var error = nil;

    [self assertNull:[plan planBinding:@{} error:@ref(error)]];
    [self assert:@"No value for the plan's parameter plate." equals:[error localizedDescription]];
    [self assert:4 equals:[error code]];
}

@end
