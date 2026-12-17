/*
 * ORMComputingTest.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// A plan's functions of values, as ORMKit's ORMPlanApply answers them
// (Tests/Fixtures/Computing.cases and .expected, Scripts/oracle.m).

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <ORMRuntime/ORMQueryPlan.j>
@import "ORMFixtures.j"

@implementation ORMComputingTest : OJTestCase

/* A case's value as a value of its kind. */
- (id)valueOf:(CPDictionary)given
{
    var kind = [given objectForKey:@"kind"],
        value = [given objectForKey:@"value"];

    if (kind === @"decimal")
        return [CPDecimalNumber decimalNumberWithString:value];

    if (kind === @"null")
        return [CPNull null];

    return value;
}

/* Whether a value is the oracle's answer: of its kind, and of its value. */
- (BOOL)value:(id)value isAnswer:(CPDictionary)answer
{
    var kind = [answer objectForKey:@"kind"],
        text = [answer objectForKey:@"value"];

    if (kind === @"nil")
        return value == nil;

    if (kind === @"decimal")
        return value != nil && value.isa != nil && [value isKindOfClass:[CPDecimalNumber class]] && [value stringValue] === text;

    if (kind === @"number")
        return ORMPlanIsNumber(value) && Number(value) === Number(text);

    if (kind === @"date")
        return value instanceof Date && value.getTime() === Math.round(Number(text) * 1000);

    return value === text;
}

- (void)testFunctionsAnswerAsORMKitDoes
{
    var cases = ORMFixtureList(@"Computing.cases"),
        expected = ORMFixtureList(@"Computing.expected"),
        mismatches = [];

    [self assert:cases.length equals:expected.length];

    for (var i = 0; i < cases.length; i++)
    {
        /* What ORMKit answers differently on Apple and GNUstep, by a bug of
           one of them (the case says which): not compared until it is
           fixed. */
        if ([cases[i] objectForKey:@"unsettled"] != nil)
            continue;

        var given = [],
            values = [cases[i] objectForKey:@"values"];

        for (var v = 0; v < values.length; v++)
            given.push([self valueOf:values[v]]);

        var answer = ORMPlanApply([cases[i] objectForKey:@"function"], given);

        if (![self value:answer isAnswer:expected[i]])
            mismatches.push(i + ": " + [cases[i] objectForKey:@"function"] + "(" + [given componentsJoinedByString:@", "] + ") is "
                + ORMPlanSaid(answer) + ", not " + [expected[i] objectForKey:@"kind"] + " " + ([expected[i] objectForKey:@"value"] || ""));
    }

    [self assert:@"" equals:mismatches.join(" | ")];
}

/* Today, which the oracle cannot answer for a later moment: the start of
   the day now is on, in UTC or in the zone named. */
- (void)testTodayIsTheDayNowIsOn
{
    var before = ORMPlanApply(@"date", [new Date()]),
        today = ORMPlanApply(@"today", []),
        after = ORMPlanApply(@"date", [new Date()]);

    [self assertTrue:today.getTime() === before.getTime() || today.getTime() === after.getTime()];

    var there = ORMPlanApply(@"todayIn", [@"Pacific/Kiritimati"]),
        here = ORMPlanApply(@"dateIn", [new Date(), @"Pacific/Kiritimati"]);

    [self assertTrue:Math.abs(there.getTime() - here.getTime()) <= 86400000];
    [self assert:0 equals:there.getTime() % 86400000];
    [self assert:ORMPlanApply(@"todayIn", [@"No/Such_Zone"]).getTime() equals:ORMPlanApply(@"today", []).getTime()];
}

@end
