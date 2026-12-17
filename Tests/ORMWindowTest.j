/*
 * ORMWindowTest.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// An aggregate over a window answers as a pass over the whole group does:
// for every function, comparison and bound, of tuples with keys repeated,
// keys and values missing, numbers and decimals mixed.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <ORMRuntime/ORMWindow.j>

var ORMTestComparisons = [@"<", @"<=", @">", @">="],
    ORMTestFunctions = [@"count", @"sum", @"average", @"max", @"min"];

/* Whether a key compares with a bound as the comparison says. */
var ORMTestHolds = function(key, comparison, bound)
{
    var order = ORMWindowCompare(key, bound);

    if (comparison === @"<")
        return order === CPOrderedAscending;

    if (comparison === @"<=")
        return order !== CPOrderedDescending;

    if (comparison === @">")
        return order === CPOrderedDescending;

    return order !== CPOrderedAscending;
};

@implementation ORMWindowTest : OJTestCase
{
    int _seed;
}

/* The same numbers each run. */
- (int)random:(int)below
{
    _seed = (_seed * 1103515245 + 12345) % 2147483648;

    return Math.floor(_seed / 2147483648 * below);
}

/* Tuples of [part, key, value]: about one in eight with no key, one in
   six with no value, a value a decimal or a double. */
- (CPArray)tuples:(int)count
{
    var tuples = [];

    for (var i = 0; i < count; i++)
    {
        var key = [self random:8] === 0 ? [CPNull null] : [self random:20],
            value = [self random:6] === 0 ? [CPNull null]
                : [self random:2] === 0 ? [CPDecimalNumber decimalNumberWithString:String([self random:1000] / 100)]
                : [self random:500] / 10 - 10;

        tuples.push([[self random:3], key, value]);
    }

    return tuples;
}

/* What a pass over the tuples answers: the function of the values of
   those whose key meets every bound. */
- (id)aggregate:(CPString)aFunction of:(CPArray)tuples where:(CPArray)bounds
{
    var count = 0,
        sum = [CPDecimalNumber zero],
        best = nil;

    for (var i = 0; i < tuples.length; i++)
    {
        var key = tuples[i][1],
            value = tuples[i][2],
            meets = key !== [CPNull null];

        for (var b = 0; b < bounds.length && meets; b++)
            meets = ORMTestHolds(key, bounds[b][0], bounds[b][1]);

        if (!meets || value === [CPNull null])
            continue;

        count++;
        sum = [sum decimalNumberByAdding:ORMPlanDecimalOf(value)];

        var order = best == nil ? nil : ORMWindowCompare(value, best);

        if (best == nil || (aFunction === @"max" ? order === CPOrderedDescending : order === CPOrderedAscending))
            best = value;
    }

    if (aFunction === @"count")
        return count;

    if (aFunction === @"sum")
        return sum;

    if (aFunction === @"average")
        return count > 0 ? [sum decimalNumberByDividingBy:[CPDecimalNumber decimalNumberWithString:String(count)]] : nil;

    return best;
}

/* Whether two answers are the same: numbers by value, decimals compared. */
- (BOOL)answer:(id)answer is:(id)wanted
{
    if (answer == nil || wanted == nil)
        return answer == wanted;

    return ORMPlanOrder(answer, wanted) === CPOrderedSame;
}

- (void)testWindowsAnswerAsAPassOverTheGroupDoes
{
    _seed = 42;

    var tuples = [self tuples:120],
        mismatches = [];

    for (var f = 0; f < ORMTestFunctions.length; f++)
    {
        var aFunction = ORMTestFunctions[f],
            window = [ORMWindow windowOf:tuples key:1 value:2 function:aFunction order:ORMWindowCompare];

        for (var c = 0; c < ORMTestComparisons.length; c++)
            for (var bound = -1; bound <= 21; bound++)
            {
                var comparison = ORMTestComparisons[c],
                    answer = [window aggregateWhereKey:comparison than:bound],
                    wanted = [self aggregate:aFunction of:tuples where:[[comparison, bound]]];

                if (![self answer:answer is:wanted])
                    mismatches.push(aFunction + " where key " + comparison + " " + bound + ": " + ORMPlanSaid(answer) + ", not "
                        + ORMPlanSaid(wanted));

                var other = ORMTestComparisons[(c + 2) % 4],
                    otherBound = bound + [self random:8],
                    between = [window aggregateWhereKey:comparison than:bound and:other than:otherBound],
                    wantedBetween = [self aggregate:aFunction of:tuples where:[[comparison, bound], [other, otherBound]]];

                if (![self answer:between is:wantedBetween])
                    mismatches.push(aFunction + " where key " + comparison + " " + bound + " and " + other + " " + otherBound + ": "
                        + ORMPlanSaid(between) + ", not " + ORMPlanSaid(wantedBetween));
            }
    }

    [self assert:@"" equals:mismatches.join(" | ")];
}

/* No comparison holds of none, or of a comparison it has not: a count or
   sum of none is 0, the others none. */
- (void)testNoBoundAdmitsNone
{
    _seed = 7;

    var tuples = [self tuples:30];

    [self assert:0 equals:[[ORMWindow windowOf:tuples key:1 value:2 function:@"count" order:ORMWindowCompare] aggregateWhereKey:@"<" than:nil]];
    [self assert:0 equals:[[ORMWindow windowOf:tuples key:1 value:2 function:@"count" order:ORMWindowCompare] aggregateWhereKey:@"=" than:3]];
    [self assert:CPOrderedSame equals:[[[ORMWindow windowOf:tuples key:1 value:2 function:@"sum" order:ORMWindowCompare]
        aggregateWhereKey:@"!=" than:3] compare:[CPDecimalNumber zero]]];
    [self assertNull:[[ORMWindow windowOf:tuples key:1 value:2 function:@"max" order:ORMWindowCompare] aggregateWhereKey:@"<" than:-5]];
    [self assertNull:[[ORMWindow windowOf:[] key:1 value:2 function:@"average" order:ORMWindowCompare] aggregateWhereKey:@">" than:0]];
}

/* With other columns, a window for each of their values, by its tuple's
   key: each answering for its part's tuples alone. */
- (void)testPartsHaveTheirOwnWindows
{
    _seed = 99;

    var tuples = [self tuples:90],
        windows = ORMWindowsOf(tuples, 1, 2, [0], @"sum", ORMWindowCompare),
        mismatches = [];

    [self assert:3 equals:[windows count]];

    for (var part = 0; part < 3; part++)
    {
        var own = [],
            window = [windows objectForKey:[[ORMTuple tupleWithValues:[part]] key]];

        for (var i = 0; i < tuples.length; i++)
            if (tuples[i][0] === part)
                own.push(tuples[i]);

        for (var bound = 0; bound < 20; bound += 3)
            if (![self answer:[window aggregateWhereKey:@"<=" than:bound] is:[self aggregate:@"sum" of:own where:[[@"<=", bound]]]])
                mismatches.push(part + " <= " + bound);
    }

    [self assert:@"" equals:mismatches.join(" | ")];
    [self assertTrue:[ORMWindowsOf(tuples, 1, 2, [], @"count", ORMWindowCompare) isKindOfClass:[ORMWindow class]]];
}

@end
