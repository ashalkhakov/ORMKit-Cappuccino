/*
 * ORMFlowSessionTest.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// Every flow walked as Scripts/oracle.m's ORMFlowOracle walks it comes to
// the steps ORMKit's does (Tests/Fixtures/Flows.expected).

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <ORMRuntime/ORMFlowSession.j>
@import "ORMFixtures.j"

@implementation ORMFlowSessionTest : OJTestCase

- (id)orNil:(id)value
{
    return value != nil ? value : @"(nil)";
}

- (id)stepOf:(ORMFlowStep)step
{
    if (step == nil)
        return @"(nil)";

    return @{ @"screen": [self orNil:[step screen]], @"name": [self orNil:[step name]], @"formName": [self orNil:[step formName]],
              @"listName": [self orNil:[step listName]], @"given": [step given], @"key": [self orNil:[step key]],
              @"overlay": [step isOverlay], @"returned": [step returned] };
}

- (id)wayOf:(ORMFlowWay)way
{
    if (way == nil)
        return @"(nil)";

    return @{ @"from": [self orNil:[way from]], @"on": [self orNil:[way on]], @"control": [self orNil:[way control]],
              @"kind": [self orNil:[way kind]], @"to": [self orNil:[way to]] };
}

- (CPDictionary)whereOf:(ORMFlowSession)flow
{
    var ways = [],
        found = [],
        each = [flow ways],
        steps = [],
        open = [flow steps];

    for (var i = 0; i < each.length; i++)
    {
        ways.push([self wayOf:each[i]]);
        found.push([[self wayOf:[flow wayOn:[each[i] on] control:nil]],
                    [self wayOf:[flow wayOn:[each[i] on] control:[each[i] control] != nil ? [each[i] control] : @"other"]]]);
    }

    for (var i = 0; i < open.length; i++)
        steps.push([self orNil:[open[i] screen]]);

    return @{ @"step": [self stepOf:[flow step]], @"steps": steps, @"ended": [flow hasEnded], @"ways": ways, @"found": found,
              @"none": [self wayOf:[flow wayOn:@"None" control:nil]] };
}

- (CPDictionary)valuesAt:(int)n
{
    return @{ @"supplierName": @"S-" + n, @"date": n, @"filter": @"f-" + n, @"order": @"o-" + n, @"none": [CPNull null] };
}

- (CPArray)walkOf:(ORMFlowSession)flow from:(CPString)entry first:(int)first
{
    var walk = [],
        error = nil,
        begun = [flow beginAt:entry key:@"k-" + entry given:@{ @"g": @"given" } error:@ref(error)];

    if (begun == nil)
        return [@{ @"error": [error localizedDescription] }];

    walk.push([self whereOf:flow]);

    for (var n = 0; n < 9 && ![flow hasEnded]; n++)
    {
        var ways = [flow ways];

        if (ways.length === 0)
            break;

        var way = ways[(n === 0 ? first : n) % ways.length],
            step = [flow take:way row:@"row-" + n result:@"result-" + n values:[self valuesAt:n]],
            at = [self whereOf:flow];

        [at setObject:[self wayOf:way] forKey:@"taken"];
        [at setObject:[self stepOf:step] forKey:@"came"];
        walk.push(at);
    }

    return walk;
}

- (CPDictionary)answersOf:(id)list
{
    var error = nil,
        flow = [[ORMFlowSession alloc] initWithPropertyList:list error:@ref(error)];

    if (flow == nil)
        return @{ @"error": [error localizedDescription] };

    var answers = @{},
        missing = nil;

    [answers setObject:[self orNil:[flow name]] forKey:@"name"];
    [answers setObject:[flow entryNames] forKey:@"entryNames"];
    [answers setObject:[flow hasEnded] forKey:@"endedUnbegun"];
    [answers setObject:[self stepOf:[flow beginAt:@"none-such" key:nil error:@ref(missing)]] forKey:@"noneSuch"];
    [answers setObject:missing != nil ? [missing localizedDescription] : @"(nil)" forKey:@"noneSuchError"];
    [flow beginAt:nil key:nil error:nil];
    [answers setObject:[self whereOf:flow] forKey:@"first"];

    var walks = [],
        entries = [flow entryNames];

    for (var e = 0; e < entries.length; e++)
    {
        [flow beginAt:entries[e] key:nil error:nil];

        var count = MAX(1, [[flow ways] count]);

        for (var first = 0; first < count; first++)
            walks.push(@{ @"entry": entries[e], @"first": first, @"walk": [self walkOf:flow from:entries[e] first:first] });
    }

    [answers setObject:walks forKey:@"walks"];

    return answers;
}

- (void)testEveryFlowWalksAsORMKitsDoes
{
    var expected = ORMFixtureList(@"Flows.expected"),
        mismatches = [];

    [self assertTrue:[expected count] >= 2 message:@"Flows.expected has flows"];

    for (var i = 0; i < [expected count]; i++)
    {
        var file = [expected[i] objectForKey:@"file"],
            wanted = [expected[i] objectForKey:@"answers"],
            answers = [self answersOf:ORMFixtureList(file)],
            keys = [[wanted allKeys] sortedArrayUsingSelector:@selector(compare:)];

        for (var k = 0; k < keys.length; k++)
        {
            var key = keys[k],
                want = [wanted objectForKey:key],
                actual = [answers objectForKey:key];

            if (key === @"walks")
            {
                for (var w = 0; w < want.length; w++)
                    if (![want[w] isEqual:actual[w]])
                        mismatches.push(file + @" walk " + w + @": expected " + ORMPlanSaid(want[w]) + @" but was " + ORMPlanSaid(actual[w]));

                if (want.length !== [actual count])
                    mismatches.push(file + @" walks: " + want.length + @" but " + [actual count]);
            }
            else if (!(want === actual || (want != nil && want.isa && [want isEqual:actual])))
                mismatches.push(file + @" " + key + @": expected " + ORMPlanSaid(want) + @" but was " + ORMPlanSaid(actual));
        }
    }

    [self assert:@"" equals:mismatches.join(@"\n")];
}

/* What is no flow's contract is refused, as ORMKit refuses it. */
- (void)testWhatIsNoFlowIsRefused
{
    var notAFlow = @"Not a flow's contract (format 1: entries, screens, transitions), as ormtool xforms --flow writes it.",
        cases = [
            [@"x", notAFlow],
            [@{ @"format": 2, @"entries": [], @"screens": @{}, @"transitions": [] }, notAFlow],
            [@{ @"format": 1, @"entries": @{}, @"screens": @{}, @"transitions": [] }, notAFlow],
            [@{ @"format": 1, @"entries": [], @"screens": @{}, @"transitions": [@{ @"from": @"A", @"to": @"B" }] },
             @"A way from A goes to B, no screen of the flow."]
        ];

    for (var i = 0; i < cases.length; i++)
    {
        var error = nil;

        [self assertNull:[[ORMFlowSession alloc] initWithPropertyList:cases[i][0] error:@ref(error)]];
        [self assert:cases[i][1] equals:[error localizedDescription]];
    }

    var error = nil,
        empty = [[ORMFlowSession alloc] initWithPropertyList:@{ @"format": 1, @"entries": [], @"screens": @{}, @"transitions": [] } error:nil];

    [self assertNull:[empty beginAt:nil key:nil error:@ref(error)]];
    [self assert:@"The flow ? has no entry at all." equals:[error localizedDescription]];
    [self assertNull:[ORMFlowSession flowNamed:@"NoSuch" error:@ref(error)]];
    [self assert:@"No bundle has NoSuch.ormflow." equals:[error localizedDescription]];
}

/* A way from another screen than where it is takes it nowhere. */
- (void)testAWayFromElsewhereIsNotTaken
{
    var flow = [[ORMFlowSession alloc] initWithPropertyList:ORMFixtureList(@"Flows/Purchasing.ormflow") error:nil],
        start = [flow beginAt:@"Start" key:nil error:nil];

    [flow beginAt:@"Confirm" key:nil error:nil];

    var confirming = [flow step],
        fromOrders = [flow ways][0];

    [flow beginAt:@"Start" key:nil error:nil];
    [flow take:[flow ways][0] row:@"r" result:nil values:nil];
    [self assert:@"ConfirmOrder" equals:[[flow step] screen]];
    [self assert:[flow step] equals:[flow take:[[ORMFlowWay alloc] init] row:nil result:nil values:nil]];
    [self assert:@"Orders" equals:[start screen]];
    [self assert:@"ConfirmOrder" equals:[confirming screen]];
    [self assertNotNull:fromOrders];
}

@end
